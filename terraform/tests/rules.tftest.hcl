# AWS 없이 mock provider로 팀 규칙을 검사한다. 막히면 AGENTS.md와 ADR부터 본다.

mock_provider "aws" {
  mock_data "aws_availability_zones" {
    defaults = {
      names = ["ap-northeast-2a", "ap-northeast-2c"]
    }
  }

  # mock이 임의 문자열을 넣으면 IAM 리소스가 JSON 검사에서 실패한다.
  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }

  mock_data "aws_iam_policy" {
    defaults = {
      arn = "arn:aws:iam::000000000000:policy/vidi-boundary"
    }
  }

  mock_resource "aws_db_instance" {
    defaults = {
      master_user_secret = [{
        kms_key_id    = "mock"
        secret_arn    = "arn:aws:secretsmanager:ap-northeast-2:000000000000:secret:mock"
        secret_status = "active"
      }]
    }
  }
}

# EC2 보안 그룹에 인바운드 규칙이 추가되는 것은 잡지 못한다.
run "database_accepts_only_server" {
  # 보안 그룹 ID를 비교하려고 mock apply로 돌린다.
  command = apply

  assert {
    condition     = aws_vpc_security_group_ingress_rule.rds_from_ec2.from_port == 3306 && aws_vpc_security_group_ingress_rule.rds_from_ec2.to_port == 3306
    error_message = "RDS 보안 그룹은 3306만 연다."
  }

  assert {
    condition = (
      aws_vpc_security_group_ingress_rule.rds_from_ec2.security_group_id == aws_security_group.rds.id &&
      aws_vpc_security_group_ingress_rule.rds_from_ec2.referenced_security_group_id == aws_security_group.ec2.id &&
      aws_vpc_security_group_ingress_rule.rds_from_ec2.cidr_ipv4 == null &&
      aws_vpc_security_group_ingress_rule.rds_from_ec2.cidr_ipv6 == null
    )
    error_message = "RDS는 IP 대역이 아니라 EC2 보안 그룹에서만 받는다."
  }
}

run "database_is_private_and_cheap" {
  command = plan

  assert {
    condition     = aws_db_instance.main.publicly_accessible == false
    error_message = "RDS를 공개하지 않는다."
  }

  assert {
    condition     = aws_db_instance.main.storage_encrypted
    error_message = "RDS 저장소를 암호화한다."
  }

  assert {
    condition     = aws_db_instance.main.multi_az == false
    error_message = "비용 때문에 단일 AZ로 둔다."
  }

  assert {
    condition     = aws_db_instance.main.backup_retention_period <= 1
    error_message = "무료 플랜 계정은 백업 보관이 1일을 넘으면 RDS 생성이 거부된다."
  }

  assert {
    condition     = aws_db_instance.main.skip_final_snapshot
    error_message = "지울 때 유료로 남는 최종 스냅샷을 만들지 않는다."
  }

  assert {
    condition     = aws_db_instance.main.ca_cert_identifier == "rds-ca-rsa2048-g1"
    error_message = "RDS 인증서 발급 기관은 vidi-backend 이미지에 넣은 CA와 같아야 한다."
  }

  assert {
    condition     = aws_db_instance.main.manage_master_user_password
    error_message = "마스터 비밀번호를 코드와 state에 두지 않는다."
  }
}

run "server_is_arm_with_imdsv2" {
  command = plan

  assert {
    condition     = startswith(aws_instance.app.instance_type, "t4g.") && endswith(data.aws_ssm_parameter.al2023_ami.name, "arm64")
    error_message = "EC2와 AMI는 ARM이다. 바꾸면 frontend, backend 이미지 빌드 플랫폼도 바꾼다."
  }

  assert {
    condition     = aws_instance.app.metadata_options[0].http_tokens == "required"
    error_message = "IMDSv2만 허용한다."
  }

  assert {
    condition     = aws_instance.app.metadata_options[0].http_put_response_hop_limit == 2
    error_message = "backend 컨테이너가 EC2 역할을 쓰려면 hop 2가 필요하다."
  }
}

run "buckets_are_private" {
  command = plan

  assert {
    condition = alltrue([
      for b in [aws_s3_bucket_public_access_block.data, aws_s3_bucket_public_access_block.signup_docs] :
      b.block_public_acls && b.block_public_policy && b.ignore_public_acls && b.restrict_public_buckets
    ])
    error_message = "두 버킷 모두 퍼블릭 접근을 막는다."
  }
}

run "only_final_manifest_triggers_queue" {
  command = plan

  assert {
    condition = length(aws_s3_bucket_notification.data.queue) == 1 && alltrue([
      for q in aws_s3_bucket_notification.data.queue : q.filter_prefix == "runs/" && q.filter_suffix == "/${var.final_manifest_name}" && var.final_manifest_name != "manifest.json"
    ])
    error_message = "수집기의 manifest.json과 섞이지 않게 최종 manifest만 큐로 보낸다."
  }
}

run "collector_manifest_name_is_rejected" {
  command = plan

  variables {
    final_manifest_name = "manifest.json"
  }

  expect_failures = [var.final_manifest_name]
}

run "deploy_is_limited" {
  command = plan

  assert {
    condition     = alltrue([for r in aws_ecr_repository.app : r.image_tag_mutability == "IMMUTABLE"])
    error_message = "롤백할 때 같은 태그가 같은 이미지이도록 태그 덮어쓰기를 막는다."
  }

  assert {
    # 모든 허용문이 aud와 sub를 StringEquals로 검사해야 한다.
    condition = alltrue([
      for svc, doc in data.aws_iam_policy_document.github_deploy_assume : length(doc.statement) > 0 && alltrue([
        for s in doc.statement : (
          anytrue([
            for c in s.condition : c.test == "StringEquals" && c.variable == "token.actions.githubusercontent.com:aud" && toset(c.values) == toset(["sts.amazonaws.com"])
          ]) &&
          anytrue([
            for c in s.condition : c.test == "StringEquals" && c.variable == "token.actions.githubusercontent.com:sub" && length(c.values) > 0 && alltrue([for v in c.values : can(regex("^repo:EWHA-VIDI@[0-9]+/vidi-${svc}@[0-9]+:environment:production$", v))])
          ]) &&
          alltrue([for c in s.condition : c.test == "StringEquals"])
        )
      ])
    ])
    error_message = "배포 역할은 불변 sub 형식의 production Environment job만 받는다."
  }

  assert {
    condition     = keys(aws_iam_role.github_deploy) == ["backend", "frontend"] && alltrue([for k, r in aws_iam_role.github_deploy : r.name == "vidi-deploy-${k}"])
    error_message = "deploy-service.yml이 역할 이름을 vidi-deploy-<서비스>로 조립한다."
  }

  assert {
    condition = alltrue([
      for k, doc in aws_ssm_document.deploy : (
        jsondecode(doc.content).parameters.ImageTag.allowedPattern == "^[0-9a-f]{40}$" &&
        jsondecode(doc.content).parameters.RequiredKeys.allowedPattern == "^[A-Z0-9_ ]*$" &&
        jsondecode(doc.content).parameters.RequiredKeys.maxChars == 2000 &&
        length(keys(jsondecode(doc.content).parameters)) == 2 &&
        # SSM Agent와 같은 Go 정규식으로 컴파일되는지 본다.
        alltrue([for p in values(jsondecode(doc.content).parameters) : can(regexall(p.allowedPattern, ""))])
      )
    ])
    error_message = "배포 문서는 커밋 SHA와 대문자 키 목록만 받는다. 따옴표가 들어가면 서버 명령에 끼어들 수 있다."
  }

  assert {
    condition = alltrue([
      for k, doc in aws_ssm_document.deploy : (
        index(jsondecode(doc.content).mainSteps[0].inputs.runCommand, "exec 9>/opt/vidi/deploy.lock") <
        min([for i, c in jsondecode(doc.content).mainSteps[0].inputs.runCommand : i if startswith(c, "flock -w ")]...) &&
        min([for i, c in jsondecode(doc.content).mainSteps[0].inputs.runCommand : i if startswith(c, "flock -w ")]...) <
        min([for i, c in jsondecode(doc.content).mainSteps[0].inputs.runCommand : i if strcontains(c, "base64 -d")]...)
      )
    ])
    error_message = "배포 문서는 잠금을 잡은 뒤에 서버 파일을 쓴다."
  }

  assert {
    condition = anytrue([
      for s in data.aws_iam_policy_document.ec2_parameters.statement : (
        s.effect == "Deny" &&
        length(setsubtract(["ssm:GetParameter", "ssm:GetParameters", "ssm:GetParametersByPath"], s.actions)) == 0 &&
        length(s.not_resources) > 0 &&
        alltrue([for r in s.not_resources : endswith(r, ":parameter/vidi") || endswith(r, ":parameter/vidi/*")])
      )
    ])
    error_message = "EC2가 /vidi 밖의 Parameter Store 값을 읽지 못하게 막는다."
  }
}

run "iam_uses_boundary" {
  command = plan

  assert {
    condition = alltrue(concat(
      [for r in concat([aws_iam_role.ec2], values(aws_iam_role.github_deploy)) : r.permissions_boundary == data.aws_iam_policy.boundary.arn],
      [aws_iam_user.colab_collector.permissions_boundary == data.aws_iam_policy.boundary.arn],
    ))
    error_message = "IAM 역할과 사용자는 vidi-boundary를 단다. 없으면 HCP Terraform 역할이 만들 수 없다."
  }
}

# 배포 문서에 들어가 서버에 쓰이는 compose 파일을 검사한다.
run "compose_keeps_cross_repo_contract" {
  command = plan

  assert {
    condition = alltrue([
      for k, doc in aws_ssm_document.deploy : contains(
        yamldecode(base64decode(split("'", [for c in jsondecode(doc.content).mainSteps[0].inputs.runCommand : c if endswith(c, "/opt/vidi/compose.yml")][0])[1])).services.backend.ports,
        "127.0.0.1:8080:8080"
      )
    ])
    error_message = "vidi-frontend의 nginx.conf가 backend:8080으로 API를 넘긴다."
  }

  assert {
    condition = alltrue([
      for k, doc in aws_ssm_document.deploy : try(
        yamldecode(base64decode(split("'", [for c in jsondecode(doc.content).mainSteps[0].inputs.runCommand : c if endswith(c, "/opt/vidi/compose.yml")][0])[1])).services.backend.mem_limit,
        null
      ) != null
    ])
    error_message = "backend 이미지가 MaxRAMPercentage=75라 메모리 제한을 건다."
  }
}

run "infra_parameters_are_plain_values" {
  command = plan

  assert {
    condition = alltrue([
      for p in aws_ssm_parameter.backend_infra :
      p.type == "String" && startswith(p.name, "/vidi/prod/infra/") && can(regex("^[A-Z][A-Z0-9_]*$", trimprefix(p.name, "/vidi/prod/infra/")))
    ])
    error_message = "infra 값은 PR plan 역할이 읽으므로 String만 두고, 키는 환경변수 이름 형식으로 /vidi/prod/infra/ 아래에 둔다."
  }
}
