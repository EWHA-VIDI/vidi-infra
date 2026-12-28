# 배포 경로와 결정 배경은 ADR 0005에 적었다.

data "aws_region" "current" {}

# 계정에 하나뿐인 공급자가 이미 있어 참조만 한다. 허용 레포는 역할의 sub 조건이 정한다.
data "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
}

# 불변 sub 형식. production Environment(main만 배포)의 job만 역할을 받는다.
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

# 역할 이름은 .github/workflows/deploy-service.yml이 조립하므로 바꾸지 않는다.
resource "aws_iam_role" "github_deploy" {
  for_each = local.github_repos

  name                 = "vidi-deploy-${each.key}"
  assume_role_policy   = data.aws_iam_policy_document.github_deploy_assume[each.key].json
  max_session_duration = 3600
  permissions_boundary = data.aws_iam_policy.boundary.arn
}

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
      # 롤백할 때 이미 올린 이미지인지 확인한다.
      "ecr:DescribeImages",
    ]
    resources = [aws_ecr_repository.app[each.key].arn]
  }

  statement {
    sid     = "RunOwnDeployDocument"
    actions = ["ssm:SendCommand"]
    resources = [
      aws_ssm_document.deploy[each.key].arn,
      aws_instance.app.arn,
    ]
  }

  # ssm:ListCommandInvocations는 계정 전체 명령 결과가 보여서 쓰지 않고 로그 그룹에서 읽는다.
  statement {
    sid       = "ReadDeployLogs"
    actions   = ["logs:FilterLogEvents"]
    resources = ["${aws_cloudwatch_log_group.deploy.arn}:*"]
  }
}

resource "aws_iam_role_policy" "github_deploy" {
  for_each = local.github_repos

  name   = "deploy"
  role   = aws_iam_role.github_deploy[each.key].id
  policy = data.aws_iam_policy_document.github_deploy[each.key].json
}

# deploy/의 파일을 문서에 넣으므로 바꾸면 apply로 반영된다. 다른 배포와 겹치지 않게 잠금을 먼저 잡는다.
resource "aws_ssm_document" "deploy" {
  for_each = local.app_services

  name            = "vidi-deploy-${each.key}"
  document_type   = "Command"
  document_format = "JSON"

  content = jsonencode({
    schemaVersion = "2.2"
    description   = "VIDI ${each.key}를 새 이미지로 배포하고, 실패하면 이전 이미지로 되돌린다."
    parameters = {
      ImageTag = {
        type           = "String"
        description    = "배포할 커밋 SHA(40자)"
        allowedPattern = "^[0-9a-f]{40}$"
      }
      RequiredKeys = {
        type        = "String"
        description = "Parameter Store에 있어야 하는 키 목록(공백 구분). backend는 비어 있으면 배포하지 않는다"
        default     = ""
        # SSM Agent 정규식은 반복 횟수 한도가 1000이라 길이는 maxChars로 따로 제한한다.
        allowedPattern = "^[A-Z0-9_ ]*$"
        maxChars       = 2000
      }
    }
    mainSteps = [{
      action = "aws:runShellScript"
      name   = "deploy"
      inputs = {
        timeoutSeconds = "1500"
        runCommand = [
          "set -euo pipefail",
          "install -d -m 700 /opt/vidi",
          "exec 9>/opt/vidi/deploy.lock",
          "flock -w 300 9 || { echo '다른 배포가 5분 넘게 끝나지 않았다.' >&2; echo 'DEPLOY_RESULT=failure-unchanged'; exit 1; }",
          "echo '${filebase64("${path.module}/../deploy/compose.yml")}' | base64 -d > /opt/vidi/compose.yml",
          "echo '${filebase64("${path.module}/../deploy/deploy.sh")}' | base64 -d > /opt/vidi/deploy.sh",
          "chmod 700 /opt/vidi/deploy.sh",
          "/opt/vidi/deploy.sh ${each.key} '{{ ImageTag }}' '{{ RequiredKeys }}'",
        ]
      }
    }]
  })
}

# workflow가 여기서 DEPLOY_RESULT 줄을 찾는다.
resource "aws_cloudwatch_log_group" "deploy" {
  name              = "/vidi/deploy"
  retention_in_days = 30
}

data "aws_iam_policy_document" "ec2_deploy_logs" {
  statement {
    sid       = "WriteDeployLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogStreams"]
    resources = ["${aws_cloudwatch_log_group.deploy.arn}:*"]
  }

  statement {
    sid       = "FindLogGroup"
    actions   = ["logs:DescribeLogGroups"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "ec2_deploy_logs" {
  name   = "deploy-logs"
  role   = aws_iam_role.ec2.id
  policy = data.aws_iam_policy_document.ec2_deploy_logs.json
}

# 비밀값은 Terraform에 넣지 않고 Parameter Store /vidi/prod/backend 등에 직접 등록한다. Terraform이 만든 값은 /vidi/prod/infra에 둔다(parameters.tf).
data "aws_iam_policy_document" "ec2_parameters" {
  statement {
    sid     = "ReadVidiParameters"
    actions = ["ssm:GetParametersByPath", "ssm:GetParameters", "ssm:GetParameter"]
    resources = [
      "arn:aws:ssm:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:parameter${local.deploy_parameter_path}",
      "arn:aws:ssm:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:parameter${local.deploy_parameter_path}/*",
    ]
  }

  # AmazonSSMManagedInstanceCore가 모든 파라미터 읽기를 허용해서 /vidi 밖은 막는다.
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
  description = "서비스별 배포 역할. GitHub에는 계정 ID만 org secret AWS_ACCOUNT_ID로 넣는다"
  value       = { for k, role in aws_iam_role.github_deploy : k => role.arn }
}
