# main 머지 후 각 레포가 자기 서비스만 배포하는 경로.
# GitHub Actions(OIDC) -> ECR에 이미지 push -> SSM 문서 vidi-deploy-<서비스> 실행 -> EC2에서 deploy.sh
# 결정 배경은 ADR 0005에 적었다.

# aws_caller_identity.current는 sqs.tf에 있다.
data "aws_region" "current" {}

# GitHub OIDC 공급자는 AWS 계정에 URL당 하나만 둘 수 있고, 계정 안의 모든 GitHub 배포 역할이 같이 쓴다.
# 이 계정에는 이미 공급자가 있어 만들지 않고 참조한다.
# 공급자는 "GitHub가 서명한 토큰을 확인한다"까지만 정하고, 어느 org·레포를 허용할지는 아래 역할의 sub 조건이 정한다.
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

# 자기 ECR 저장소에 push하고, 자기 서비스의 SSM 문서만 실행할 수 있다.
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

  # 자기 서비스 문서만 실행한다. 다른 서비스를 배포하거나 롤백할 수 없다.
  statement {
    sid     = "RunOwnDeployDocument"
    actions = ["ssm:SendCommand"]
    resources = [
      aws_ssm_document.deploy[each.key].arn,
      aws_instance.app.arn,
    ]
  }

  # 결과는 배포 로그 그룹에서만 읽는다. ssm:ListCommandInvocations는 계정 전체 명령 결과를
  # 보여 줘서 같은 계정의 다른 프로젝트 출력까지 읽을 수 있으므로 쓰지 않는다.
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

# 서비스별 배포 문서. 커밋 SHA만 받아 deploy.sh를 실행한다.
# compose.yml과 deploy.sh는 이 레포의 deploy/에서 읽어 문서에 넣으므로, 바꾸면 apply로 반영된다.
# 다른 배포가 파일을 쓰는 중에 덮어쓰지 않게, 잠금을 잡은 뒤 파일을 쓰고 실행한다.
# 시간 상한은 deploy.sh 머리말에 적었다(잠금 300초 + 헬스체크 최대 약 240초씩 두 번 + 이미지 받기).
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
          "/opt/vidi/deploy.sh ${each.key} '{{ ImageTag }}'",
        ]
      }
    }]
  })
}

# 배포 출력. workflow는 SendCommand에 이 그룹을 지정하고, 여기서 DEPLOY_RESULT 줄을 찾는다.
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
  description = "각 레포 production Environment의 AWS_DEPLOY_ROLE_ARN secret에 넣을 값"
  value       = { for k, role in aws_iam_role.github_deploy : k => role.arn }
}
