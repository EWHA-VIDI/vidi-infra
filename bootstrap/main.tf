data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  region     = data.aws_region.current.region
  arn_prefix = "${local.region}:${local.account_id}"
}

# Terraform Cloud가 실행마다 발급하는 토큰을 믿는다. 액세스 키를 두지 않는다.
resource "aws_iam_openid_connect_provider" "tfc" {
  url            = "https://app.terraform.io"
  client_id_list = ["aws.workload.identity"]
}

data "aws_iam_policy_document" "tfc_assume" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.tfc.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "app.terraform.io:aud"
      values   = ["aws.workload.identity"]
    }

    # 이 조직, 프로젝트, 워크스페이스의 plan과 apply만 받는다.
    condition {
      test     = "StringLike"
      variable = "app.terraform.io:sub"
      values   = ["organization:${var.tfc_organization}:project:${var.tfc_project}:workspace:${var.tfc_workspace}:run_phase:*"]
    }
  }
}

resource "aws_iam_role" "tfc" {
  name                 = "vidi-terraform-cloud"
  assume_role_policy   = data.aws_iam_policy_document.tfc_assume.json
  max_session_duration = 3600
}

# vidi 역할과 사용자가 가질 수 있는 최대 권한. 메인 코드의 IAM 역할과 사용자는 이 경계를 달아야 만들 수 있다.
# Terraform Cloud 역할이 새 역할에 관리자 권한을 붙여 권한을 넓히는 것을 막는다.
data "aws_iam_policy_document" "boundary" {
  statement {
    sid       = "VidiStorageAndQueue"
    actions   = ["s3:*", "sqs:*"]
    resources = ["arn:aws:s3:::vidi-*", "arn:aws:sqs:${local.arn_prefix}:vidi-*"]
  }

  statement {
    sid       = "VidiImages"
    actions   = ["ecr:*"]
    resources = ["arn:aws:ecr:${local.arn_prefix}:repository/vidi-*"]
  }

  statement {
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  # AmazonSSMManagedInstanceCore가 쓰는 SSM 에이전트 동작
  statement {
    sid = "SsmAgent"
    actions = [
      "ssm:DescribeAssociation",
      "ssm:GetDeployablePatchSnapshotForInstance",
      "ssm:GetDocument",
      "ssm:DescribeDocument",
      "ssm:GetManifest",
      "ssm:ListAssociations",
      "ssm:ListInstanceAssociations",
      "ssm:PutInventory",
      "ssm:PutComplianceItems",
      "ssm:PutConfigurePackageResult",
      "ssm:UpdateAssociationStatus",
      "ssm:UpdateInstanceAssociationStatus",
      "ssm:UpdateInstanceInformation",
      "ssmmessages:*",
      "ec2messages:*",
    ]
    resources = ["*"]
  }

  statement {
    sid       = "VidiParameters"
    actions   = ["ssm:GetParameter", "ssm:GetParameters", "ssm:GetParametersByPath"]
    resources = ["arn:aws:ssm:${local.arn_prefix}:parameter/vidi", "arn:aws:ssm:${local.arn_prefix}:parameter/vidi/*"]
  }

  # 배포 문서만 실행할 수 있다. AWS-RunShellScript 같은 다른 문서로는 어떤 인스턴스에도 명령을 보낼 수 없다.
  statement {
    sid       = "RunVidiDeployDocument"
    actions   = ["ssm:SendCommand"]
    resources = ["arn:aws:ssm:${local.arn_prefix}:document/vidi-*", "arn:aws:ec2:${local.arn_prefix}:instance/*"]
  }

  statement {
    sid       = "VidiLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogStreams", "logs:FilterLogEvents"]
    resources = ["arn:aws:logs:${local.arn_prefix}:log-group:/vidi/*"]
  }

  statement {
    sid       = "FindLogGroups"
    actions   = ["logs:DescribeLogGroups"]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "boundary" {
  name   = "vidi-boundary"
  policy = data.aws_iam_policy_document.boundary.json
}

# 같은 계정의 다른 프로젝트 리소스를 건드리지 않도록, 이름을 정할 수 있는 리소스는 vidi 이름으로만 허용한다.
# EC2처럼 이름으로 묶을 수 없는 리소스는 넓게 허용하되, Project 태그가 vidi가 아닌 리소스의 변경은 막는다.
data "aws_iam_policy_document" "tfc" {
  statement {
    sid = "ReadForPlan"
    actions = [
      "ec2:Describe*",
      "ec2:GetSecurityGroupsForVpc",
      "rds:Describe*",
      "rds:ListTagsForResource",
      "iam:Get*",
      "iam:List*",
      "s3:ListAllMyBuckets",
      "sqs:ListQueues",
      "ecr:DescribeRepositories",
      "ssm:DescribeParameters",
      "ssm:ListDocuments",
      "logs:DescribeLogGroups",
      "secretsmanager:DescribeSecret",
      "kms:DescribeKey",
      "sts:GetCallerIdentity",
    ]
    resources = ["*"]
  }

  statement {
    sid       = "ReadPublicAmiParameter"
    actions   = ["ssm:GetParameter", "ssm:GetParameters"]
    resources = ["arn:aws:ssm:${local.region}::parameter/aws/service/*"]
  }

  # 권한을 붙이거나 만드는 동작은 vidi-boundary가 달린 역할과 사용자에만 허용한다.
  statement {
    sid = "GrantOnlyWithinBoundary"
    actions = [
      "iam:CreateRole",
      "iam:PutRolePolicy",
      "iam:DeleteRolePolicy",
      "iam:AttachRolePolicy",
      "iam:DetachRolePolicy",
      "iam:PutRolePermissionsBoundary",
      "iam:CreateUser",
      "iam:PutUserPolicy",
      "iam:DeleteUserPolicy",
      "iam:AttachUserPolicy",
      "iam:DetachUserPolicy",
      "iam:PutUserPermissionsBoundary",
    ]
    resources = [
      "arn:aws:iam::${local.account_id}:role/vidi-*",
      "arn:aws:iam::${local.account_id}:user/vidi-*",
    ]

    condition {
      test     = "StringEquals"
      variable = "iam:PermissionsBoundary"
      values   = [aws_iam_policy.boundary.arn]
    }
  }

  statement {
    sid = "ManageVidiIam"
    actions = [
      "iam:DeleteRole",
      "iam:UpdateRole",
      "iam:UpdateRoleDescription",
      "iam:UpdateAssumeRolePolicy",
      "iam:TagRole",
      "iam:UntagRole",
      "iam:DeleteUser",
      "iam:TagUser",
      "iam:UntagUser",
      "iam:CreateInstanceProfile",
      "iam:DeleteInstanceProfile",
      "iam:TagInstanceProfile",
      "iam:UntagInstanceProfile",
      "iam:AddRoleToInstanceProfile",
      "iam:RemoveRoleFromInstanceProfile",
    ]
    resources = [
      "arn:aws:iam::${local.account_id}:role/vidi-*",
      "arn:aws:iam::${local.account_id}:user/vidi-*",
      "arn:aws:iam::${local.account_id}:instance-profile/vidi-*",
    ]
  }

  statement {
    sid    = "KeepBoundary"
    effect = "Deny"
    actions = [
      "iam:DeleteRolePermissionsBoundary",
      "iam:DeleteUserPermissionsBoundary",
    ]
    resources = ["*"]
  }

  statement {
    sid       = "DenyChangingThisRole"
    effect    = "Deny"
    actions   = ["iam:*"]
    resources = [aws_iam_role.tfc.arn]
  }

  statement {
    sid       = "ManageVidiS3"
    actions   = ["s3:*"]
    resources = ["arn:aws:s3:::vidi-*"]
  }

  statement {
    sid       = "ManageVidiSqs"
    actions   = ["sqs:*"]
    resources = ["arn:aws:sqs:${local.arn_prefix}:vidi-*"]
  }

  statement {
    sid       = "ManageVidiEcr"
    actions   = ["ecr:*"]
    resources = ["arn:aws:ecr:${local.arn_prefix}:repository/vidi-*"]
  }

  statement {
    sid     = "ManageVidiSsm"
    actions = ["ssm:*"]
    resources = [
      "arn:aws:ssm:${local.arn_prefix}:document/vidi-*",
      "arn:aws:ssm:${local.arn_prefix}:parameter/vidi/*",
    ]
  }

  statement {
    sid       = "ManageVidiLogs"
    actions   = ["logs:*"]
    resources = ["arn:aws:logs:${local.arn_prefix}:log-group:/vidi/*"]
  }

  statement {
    sid     = "ManageVidiRds"
    actions = ["rds:*"]
    resources = [
      "arn:aws:rds:${local.arn_prefix}:db:vidi*",
      "arn:aws:rds:${local.arn_prefix}:subgrp:vidi*",
    ]
  }

  # DB를 만들 때 기본 옵션 그룹과 파라미터 그룹에도 권한을 확인한다.
  statement {
    sid     = "UseDefaultRdsGroups"
    actions = ["rds:CreateDBInstance", "rds:ModifyDBInstance"]
    resources = [
      "arn:aws:rds:${local.arn_prefix}:og:default:*",
      "arn:aws:rds:${local.arn_prefix}:pg:default.*",
    ]
  }

  # manage_master_user_password로 RDS가 만드는 비밀값
  statement {
    sid       = "RdsManagedSecret"
    actions   = ["secretsmanager:CreateSecret", "secretsmanager:TagResource", "secretsmanager:RotateSecret"]
    resources = ["arn:aws:secretsmanager:${local.arn_prefix}:secret:rds!*"]
  }

  statement {
    sid       = "ManageNetworkAndServer"
    actions   = ["ec2:*"]
    resources = ["*"]
  }

  statement {
    # 일부 EC2·RDS 동작은 aws:ResourceTag를 지원하지 않아 이 Deny가 적용되지 않는다. 완전한 분리는 계정 분리뿐이다.
    sid       = "DenyOtherProjectResources"
    effect    = "Deny"
    actions   = ["ec2:*", "rds:*"]
    resources = ["*"]

    condition {
      test     = "Null"
      variable = "aws:ResourceTag/Project"
      values   = ["false"]
    }

    condition {
      test     = "StringNotEquals"
      variable = "aws:ResourceTag/Project"
      values   = ["vidi"]
    }
  }

  statement {
    sid       = "PassEc2Role"
    actions   = ["iam:PassRole"]
    resources = ["arn:aws:iam::${local.account_id}:role/vidi-ec2"]

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ec2.amazonaws.com"]
    }
  }

  statement {
    sid       = "RdsServiceLinkedRole"
    actions   = ["iam:CreateServiceLinkedRole"]
    resources = ["arn:aws:iam::${local.account_id}:role/aws-service-role/rds.amazonaws.com/*"]

    condition {
      test     = "StringEquals"
      variable = "iam:AWSServiceName"
      values   = ["rds.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "tfc" {
  name   = "terraform"
  role   = aws_iam_role.tfc.id
  policy = data.aws_iam_policy_document.tfc.json
}

data "tfe_project" "main" {
  name = var.tfc_project
}

resource "tfe_workspace" "main" {
  name              = var.tfc_workspace
  project_id        = data.tfe_project.main.id
  working_directory = "terraform"
  terraform_version = "1.17.3"
  auto_apply        = false

  # deploy/의 파일도 SSM 문서에 들어가므로 바뀌면 plan을 돌린다.
  file_triggers_enabled = true
  trigger_patterns      = ["terraform/**/*", "deploy/**/*"]

  vcs_repo {
    identifier                 = "EWHA-VIDI/vidi-infra"
    branch                     = "main"
    github_app_installation_id = var.github_app_installation_id
  }
}

resource "tfe_variable" "aws_auth" {
  workspace_id = tfe_workspace.main.id
  category     = "env"
  key          = "TFC_AWS_PROVIDER_AUTH"
  value        = "true"
}

resource "tfe_variable" "aws_role" {
  workspace_id = tfe_workspace.main.id
  category     = "env"
  key          = "TFC_AWS_RUN_ROLE_ARN"
  value        = aws_iam_role.tfc.arn
}

output "workspace_url" {
  description = "메인 워크스페이스 주소"
  value       = tfe_workspace.main.html_url
}

output "boundary_policy_arn" {
  description = "메인 코드의 IAM 역할과 사용자에 다는 권한 경계"
  value       = aws_iam_policy.boundary.arn
}
