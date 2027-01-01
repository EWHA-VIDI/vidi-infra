terraform {
  required_version = "~> 1.17.0"

  required_providers {
    cloudflare = {
      source = "cloudflare/cloudflare"
      # v5는 마이너 버전에서도 import와 plan 동작이 바뀌어 정확히 고정한다.
      version = "5.30.0"
    }
  }
}

# 토큰은 CLOUDFLARE_API_TOKEN 환경변수로 넣는다.
provider "cloudflare" {}
