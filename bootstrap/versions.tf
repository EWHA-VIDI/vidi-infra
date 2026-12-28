# Terraform Cloud가 메인 코드(terraform/)를 실행하는 데 필요한 것을 만든다.
# 메인 워크스페이스는 이 역할이 있어야 돌아가므로 여기서는 사람이 로컬에서 한 번 apply한다.
terraform {
  required_version = "~> 1.17.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
    tfe = {
      source  = "hashicorp/tfe"
      version = "~> 0.70"
    }
  }
}

provider "aws" {
  region = "ap-northeast-2"

  default_tags {
    tags = {
      Project   = "vidi"
      ManagedBy = "terraform-bootstrap"
    }
  }
}

# 토큰은 TFE_TOKEN 환경변수로 넣는다.
provider "tfe" {
  organization = var.tfc_organization
}
