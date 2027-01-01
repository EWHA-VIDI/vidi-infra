data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  region     = data.aws_region.current.region
  arn_prefix = "${local.region}:${local.account_id}"
  tfc_sub    = "organization:${var.tfc_organization}:project:${var.tfc_project}:workspace:${var.tfc_workspace}"
}

# HCP Terraform이 실행마다 발급하는 토큰을 믿는다. 액세스 키를 두지 않는다.
resource "aws_iam_openid_connect_provider" "tfc" {
  url            = "https://app.terraform.io"
  client_id_list = ["aws.workload.identity"]
}

# PR의 plan은 누구나 코드를 바꿔 실행할 수 있어서 읽기 역할로, apply는 쓰기 역할로 나눈다.
data "aws_iam_policy_document" "tfc_assume" {
  for_each = toset(["plan", "apply"])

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

    condition {
      test     = "StringEquals"
      variable = "app.terraform.io:sub"
      values   = ["${local.tfc_sub}:run_phase:${each.key}"]
    }
  }
}

resource "aws_iam_role" "tfc" {
  for_each = toset(["plan", "apply"])

  name                 = "vidi-terraform-${each.key}"
  assume_role_policy   = data.aws_iam_policy_document.tfc_assume[each.key].json
  max_session_duration = 3600
}

# vidi 역할과 사용자가 가질 수 있는 최대 권한. 메인 코드의 IAM 역할과 사용자는 이 경계를 달아야 만들 수 있다.
# apply 역할이 새 역할에 관리자 권한을 붙여 권한을 넓히는 것을 막는다.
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

  # 명령은 vidi 문서로, Project=vidi 태그가 붙은 서버에만 보낼 수 있다.
  # 문서를 바꿀 수 있는 apply 역할이 같은 계정의 다른 프로젝트 서버로 대상을 넓히지 못하게 한다.
  statement {
    sid       = "RunVidiDocument"
    actions   = ["ssm:SendCommand"]
    resources = ["arn:aws:ssm:${local.arn_prefix}:document/vidi-*"]
  }

  statement {
    sid       = "OnVidiServers"
    actions   = ["ssm:SendCommand"]
    resources = ["arn:aws:ec2:${local.arn_prefix}:instance/*"]

    condition {
      test     = "StringEquals"
      variable = "ssm:resourceTag/Project"
      values   = ["vidi"]
    }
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

# plan(refresh)에 필요한 읽기 권한. 비밀값(Secrets Manager 값, /vidi/prod/infra 밖의 Parameter Store 값)은 읽지 않는다.
data "aws_iam_policy_document" "tfc_read" {
  statement {
    sid = "Describe"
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
      "logs:Describe*",
      "logs:ListTagsForResource",
      "logs:ListTagsLogGroup",
      "secretsmanager:DescribeSecret",
      "kms:DescribeKey",
      "sts:GetCallerIdentity",
    ]
    resources = ["*"]
  }

  # 버킷 설정만 읽는다. vidi-* 패턴은 객체 경로에도 맞으므로 객체를 읽는 동작은 넣지 않는다(가입 서류).
  # ListBucket은 Terraform이 버킷 존재를 확인(HeadBucket)할 때 필요하다.
  statement {
    sid = "ReadVidiBucketSettings"
    actions = [
      "s3:GetBucket*",
      "s3:ListBucket",
      "s3:GetEncryptionConfiguration",
      "s3:GetLifecycleConfiguration",
      "s3:GetReplicationConfiguration",
      "s3:GetAccelerateConfiguration",
      "s3:GetIntelligentTieringConfiguration",
      "s3:GetAnalyticsConfiguration",
      "s3:GetInventoryConfiguration",
      "s3:GetMetricsConfiguration",
    ]
    resources = ["arn:aws:s3:::vidi-*"]
  }

  statement {
    sid       = "ReadVidiQueuesAndImages"
    actions   = ["sqs:Get*", "sqs:List*", "ecr:Describe*", "ecr:Get*", "ecr:List*"]
    resources = ["arn:aws:sqs:${local.arn_prefix}:vidi-*", "arn:aws:ecr:${local.arn_prefix}:repository/vidi-*"]
  }

  statement {
    sid       = "ReadVidiDocuments"
    actions   = ["ssm:DescribeDocument*", "ssm:GetDocument", "ssm:ListTagsForResource"]
    resources = ["arn:aws:ssm:${local.arn_prefix}:document/vidi-*"]
  }

  statement {
    sid       = "ReadPublicAmiParameter"
    actions   = ["ssm:GetParameter", "ssm:GetParameters"]
    resources = ["arn:aws:ssm:${local.region}::parameter/aws/service/*"]
  }

  # 메인 코드가 backend에 넘기는 인프라 값. 이 경로에는 비밀이 아닌 String만 둔다.
  statement {
    sid       = "ReadInfraParameters"
    actions   = ["ssm:GetParameter", "ssm:GetParameters", "ssm:ListTagsForResource"]
    resources = ["arn:aws:ssm:${local.arn_prefix}:parameter/vidi/prod/infra/*"]
  }
}

resource "aws_iam_role_policy" "tfc_plan" {
  name   = "terraform-plan"
  role   = aws_iam_role.tfc["plan"].id
  policy = data.aws_iam_policy_document.tfc_read.json
}

# apply 권한. 이름을 정할 수 있는 리소스는 vidi 이름으로만 허용한다.
# EC2는 필요한 동작만 서울 리전에서 허용하고, Project 태그가 vidi가 아닌 리소스의 변경은 막는다.
data "aws_iam_policy_document" "tfc_write" {
  # 권한을 주거나 신뢰 대상을 바꾸는 동작은 vidi-boundary가 달린 역할과 사용자에만 허용한다.
  statement {
    sid = "GrantOnlyWithinBoundary"
    actions = [
      "iam:CreateRole",
      "iam:PutRolePolicy",
      "iam:DeleteRolePolicy",
      "iam:AttachRolePolicy",
      "iam:DetachRolePolicy",
      "iam:PutRolePermissionsBoundary",
      "iam:UpdateAssumeRolePolicy",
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
    sid       = "KeepBoundary"
    effect    = "Deny"
    actions   = ["iam:DeleteRolePermissionsBoundary", "iam:DeleteUserPermissionsBoundary"]
    resources = ["*"]
  }

  statement {
    sid       = "DenyChangingTerraformRoles"
    effect    = "Deny"
    actions   = ["iam:*"]
    resources = [for r in aws_iam_role.tfc : r.arn]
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
    sid       = "ManageVidiS3"
    actions   = ["s3:*"]
    resources = ["arn:aws:s3:::vidi-*"]
  }

  # Terraform은 버킷만 관리한다. 수집 데이터와 가입 서류 객체는 읽거나 바꾸지 못하게 한다.
  statement {
    sid       = "NoObjectAccess"
    effect    = "Deny"
    actions   = ["s3:GetObject*", "s3:PutObject*", "s3:DeleteObject*", "s3:RestoreObject"]
    resources = ["arn:aws:s3:::vidi-*/*"]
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
      "arn:aws:rds:${local.arn_prefix}:pg:vidi*",
    ]
  }

  # DB를 만들 때 기본 옵션 그룹에도 권한을 확인한다. 파라미터 그룹은 vidi 것을 쓴다.
  statement {
    sid       = "UseDefaultRdsGroups"
    actions   = ["rds:CreateDBInstance", "rds:ModifyDBInstance"]
    resources = ["arn:aws:rds:${local.arn_prefix}:og:default:*"]
  }

  # manage_master_user_password로 RDS가 대신 만드는 비밀값만 허용한다.
  # aws:CalledViaFirst가 이 경로에 항상 붙는지 문서로 확정되지 않았다. 첫 apply에서 RDS 생성이 이 권한으로 실패하면 조건을 다시 본다.
  statement {
    sid       = "RdsManagedSecret"
    actions   = ["secretsmanager:CreateSecret", "secretsmanager:TagResource", "secretsmanager:RotateSecret"]
    resources = ["arn:aws:secretsmanager:${local.arn_prefix}:secret:rds!*"]

    condition {
      test     = "StringEquals"
      variable = "aws:CalledViaFirst"
      values   = ["rds.amazonaws.com"]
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

  # terraform/의 네트워크와 서버에 필요한 동작만 연다. 계정 설정이나 예약 구매 같은 동작은 넣지 않는다.
  statement {
    sid = "ManageNetworkAndServer"
    actions = [
      "ec2:CreateVpc", "ec2:DeleteVpc", "ec2:ModifyVpcAttribute",
      "ec2:CreateSubnet", "ec2:DeleteSubnet", "ec2:ModifySubnetAttribute",
      "ec2:CreateInternetGateway", "ec2:DeleteInternetGateway", "ec2:AttachInternetGateway", "ec2:DetachInternetGateway",
      "ec2:CreateRouteTable", "ec2:DeleteRouteTable", "ec2:CreateRoute", "ec2:DeleteRoute", "ec2:ReplaceRoute",
      "ec2:AssociateRouteTable", "ec2:DisassociateRouteTable", "ec2:ReplaceRouteTableAssociation",
      "ec2:CreateVpcEndpoint", "ec2:ModifyVpcEndpoint", "ec2:DeleteVpcEndpoints",
      "ec2:CreateSecurityGroup", "ec2:DeleteSecurityGroup",
      "ec2:AuthorizeSecurityGroupIngress", "ec2:AuthorizeSecurityGroupEgress",
      "ec2:RevokeSecurityGroupIngress", "ec2:RevokeSecurityGroupEgress",
      "ec2:ModifySecurityGroupRules", "ec2:UpdateSecurityGroupRuleDescriptionsIngress", "ec2:UpdateSecurityGroupRuleDescriptionsEgress",
      "ec2:RunInstances", "ec2:TerminateInstances", "ec2:StartInstances", "ec2:StopInstances",
      "ec2:ModifyInstanceAttribute", "ec2:ModifyInstanceMetadataOptions", "ec2:ModifyNetworkInterfaceAttribute", "ec2:ModifyVolume",
      "ec2:AssociateIamInstanceProfile", "ec2:ReplaceIamInstanceProfileAssociation", "ec2:DisassociateIamInstanceProfile",
      "ec2:CreateTags", "ec2:DeleteTags",
    ]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = [local.region]
    }
  }

  # 일부 EC2·RDS 동작은 aws:ResourceTag를 지원하지 않아 이 Deny가 적용되지 않는다. 완전한 분리는 계정 분리뿐이다.
  statement {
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
}

# apply 역할은 plan에 필요한 읽기 권한도 함께 갖는다.
resource "aws_iam_role_policy" "tfc_apply_read" {
  name   = "terraform-read"
  role   = aws_iam_role.tfc["apply"].id
  policy = data.aws_iam_policy_document.tfc_read.json
}

resource "aws_iam_role_policy" "tfc_apply_write" {
  name   = "terraform-write"
  role   = aws_iam_role.tfc["apply"].id
  policy = data.aws_iam_policy_document.tfc_write.json
}

# GitHub 조직에 설치된 HCP Terraform GitHub App을 찾는다. 설치는 GitHub에서 사람이 한다.
data "tfe_github_app_installation" "main" {
  name = var.github_owner
}

data "tfe_project" "main" {
  name = var.tfc_project
}

resource "tfe_workspace" "main" {
  name              = var.tfc_workspace
  project_id        = data.tfe_project.main.id
  working_directory = "terraform"
  terraform_version = "1.17.3"
  auto_apply        = true

  # deploy/의 파일도 SSM 문서에 들어가므로 바뀌면 plan을 돌린다.
  file_triggers_enabled = true
  trigger_patterns      = ["terraform/**/*", "deploy/**/*"]

  vcs_repo {
    identifier                 = "${var.github_owner}/vidi-infra"
    branch                     = "main"
    github_app_installation_id = data.tfe_github_app_installation.main.id
  }
}

# cloudflare/를 실행할 워크스페이스. 메인과 같이 PR에서 plan하고 main에서 자동 apply한다. AWS 역할은 주지 않는다.
resource "tfe_workspace" "cloudflare" {
  name              = var.tfc_cloudflare_workspace
  project_id        = data.tfe_project.main.id
  working_directory = "cloudflare"
  terraform_version = "1.17.3"
  auto_apply        = var.cloudflare_auto_apply
  # 변수를 넣기 전에 실행되지 않게 한다.
  queue_all_runs = false
  # PR 코드가 이 워크스페이스의 토큰으로 실행된다. 토큰 권한은 docs/cloudflare-import.md를 따른다.
  speculative_enabled = true

  file_triggers_enabled = true
  trigger_patterns      = ["cloudflare/**/*"]

  vcs_repo {
    identifier                 = "${var.github_owner}/vidi-infra"
    branch                     = "main"
    github_app_installation_id = data.tfe_github_app_installation.main.id
  }
}

resource "tfe_variable" "aws_auth" {
  workspace_id = tfe_workspace.main.id
  category     = "env"
  key          = "TFC_AWS_PROVIDER_AUTH"
  value        = "true"
}

resource "tfe_variable" "aws_plan_role" {
  workspace_id = tfe_workspace.main.id
  category     = "env"
  key          = "TFC_AWS_PLAN_ROLE_ARN"
  value        = aws_iam_role.tfc["plan"].arn
}

resource "tfe_variable" "aws_apply_role" {
  workspace_id = tfe_workspace.main.id
  category     = "env"
  key          = "TFC_AWS_APPLY_ROLE_ARN"
  value        = aws_iam_role.tfc["apply"].arn
}

output "workspace_url" {
  description = "메인 워크스페이스 주소"
  value       = tfe_workspace.main.html_url
}

output "boundary_policy_arn" {
  description = "메인 코드의 IAM 역할과 사용자에 다는 권한 경계"
  value       = aws_iam_policy.boundary.arn
}
