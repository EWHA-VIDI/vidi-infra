# main 머지 후 각 레포가 자기 서비스만 배포하는 경로.
# GitHub Actions(OIDC) -> ECR에 이미지 push -> SSM 문서 vidi-deploy 실행 -> EC2에서 deploy.sh
# 결정 배경은 ADR 0005에 적었다.

# aws_caller_identity.current는 sqs.tf에 있다.
data "aws_region" "current" {}

# GitHub OIDC 공급자는 URL당 계정에 하나만 만들 수 있다.
# 이 계정에는 다른 프로젝트가 만든 공급자가 이미 있어 참조만 한다.
data "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
}

# VIDI 레포는 불변 sub 형식을 쓴다(repo:조직@조직ID/레포@레포ID:...).
# production Environment에서 실행한 job만 역할을 받는다. Environment는 main 브랜치만 배포하도록 제한한다.
locals {
  github_repos = {
    frontend = "repo:EWHA-VIDI@332422342/vidi-frontend@1450429266"
    backend  = "repo:EWHA-VIDI@332422342/vidi-backend@1450424096"
  }

  deploy_parameter_path = "/vidi/prod"
}

data "aws_iam_policy_document" "github_deploy_assume" {
  for_each = local.github_repos

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [data.aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["${each.value}:environment:production"]
    }
  }
}

resource "aws_iam_role" "github_deploy" {
  for_each = local.github_repos

  name                 = "vidi-deploy-${each.key}"
  assume_role_policy   = data.aws_iam_policy_document.github_deploy_assume[each.key].json
  max_session_duration = 3600
}

# 자기 ECR 저장소에 push하고, 전용 SSM 문서만 실행할 수 있다.
# AWS-RunShellScript는 허용하지 않아 서버에서 임의 명령을 실행할 수 없다.
data "aws_iam_policy_document" "github_deploy" {
  for_each = local.github_repos

  statement {
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  statement {
    sid = "PushOwnImage"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:InitiateLayerUpload",
      "ecr:UploadLayerPart",
      "ecr:CompleteLayerUpload",
      "ecr:PutImage",
      "ecr:BatchGetImage",
      # 같은 SHA를 다시 배포(롤백)할 때 이미 올린 이미지가 있는지 확인한다.
      "ecr:DescribeImages",
    ]
    resources = [aws_ecr_repository.app[each.key].arn]
  }

  statement {
    sid     = "RunDeployDocument"
    actions = ["ssm:SendCommand"]
    resources = [
      aws_ssm_document.deploy.arn,
      aws_instance.app.arn,
    ]
  }

  statement {
    sid = "ReadCommandResult"
    actions = [
      "ssm:ListCommandInvocations",
      "ssm:GetCommandInvocation",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "github_deploy" {
  for_each = local.github_repos

  name   = "deploy"
  role   = aws_iam_role.github_deploy[each.key].id
  policy = data.aws_iam_policy_document.github_deploy[each.key].json
}

# 배포 문서. 서비스 이름과 커밋 SHA만 받아 deploy.sh를 실행한다.
# compose.yml과 deploy.sh는 이 레포의 deploy/에서 읽어 문서에 넣으므로, 바꾸면 apply로 반영된다.
resource "aws_ssm_document" "deploy" {
  name            = "vidi-deploy"
  document_type   = "Command"
  document_format = "JSON"

  content = jsonencode({
    schemaVersion = "2.2"
    description   = "VIDI 서비스 하나를 새 이미지로 배포하고, 실패하면 이전 이미지로 되돌린다."
    parameters = {
      Service = {
        type          = "String"
        allowedValues = tolist(local.app_services)
      }
      ImageTag = {
        type           = "String"
        description    = "배포할 커밋 SHA(40자)"
        allowedPattern = "^[0-9a-f]{40}$"
      }
    }
    mainSteps = [{
      action = "aws:runShellScript"
      name   = "deploy"
      inputs = {
        timeoutSeconds = "900"
        runCommand = [
          "set -euo pipefail",
          "install -d -m 700 /opt/vidi",
          "echo '${filebase64("${path.module}/../deploy/compose.yml")}' | base64 -d > /opt/vidi/compose.yml",
          "echo '${filebase64("${path.module}/../deploy/deploy.sh")}' | base64 -d > /opt/vidi/deploy.sh",
          "chmod 700 /opt/vidi/deploy.sh",
          "/opt/vidi/deploy.sh '{{ Service }}' '{{ ImageTag }}'",
        ]
      }
    }]
  })
}

# EC2가 배포할 때 읽는 비밀값. 값은 Terraform에 넣지 않고 Parameter Store에 직접 등록한다.
data "aws_iam_policy_document" "ec2_parameters" {
  statement {
    sid     = "ReadVidiParameters"
    actions = ["ssm:GetParametersByPath", "ssm:GetParameters", "ssm:GetParameter"]
    resources = [
      "arn:aws:ssm:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:parameter${local.deploy_parameter_path}",
      "arn:aws:ssm:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:parameter${local.deploy_parameter_path}/*",
    ]
  }

  # AmazonSSMManagedInstanceCore가 모든 파라미터 읽기를 허용한다.
  # 같은 계정의 다른 프로젝트 비밀값을 읽지 못하게 /vidi 밖은 막는다.
  statement {
    sid    = "DenyOtherParameters"
    effect = "Deny"
    actions = [
      "ssm:GetParameter",
      "ssm:GetParameters",
      "ssm:GetParametersByPath",
      "ssm:GetParameterHistory",
    ]
    not_resources = [
      "arn:aws:ssm:*:${data.aws_caller_identity.current.account_id}:parameter/vidi",
      "arn:aws:ssm:*:${data.aws_caller_identity.current.account_id}:parameter/vidi/*",
    ]
  }
}

resource "aws_iam_role_policy" "ec2_parameters" {
  name   = "ssm-parameters"
  role   = aws_iam_role.ec2.id
  policy = data.aws_iam_policy_document.ec2_parameters.json
}

output "github_deploy_role_arns" {
  description = "각 레포 production Environment의 AWS_DEPLOY_ROLE_ARN 변수에 넣을 값"
  value       = { for k, role in aws_iam_role.github_deploy : k => role.arn }
}
