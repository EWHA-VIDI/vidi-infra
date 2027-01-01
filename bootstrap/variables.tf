variable "tfc_organization" {
  description = "HCP Terraform 조직 이름"
  type        = string
}

variable "tfc_project" {
  description = "워크스페이스를 둘 HCP Terraform 프로젝트 이름"
  type        = string
  default     = "Default Project"
}

variable "tfc_workspace" {
  description = "메인 코드(terraform/)를 실행할 워크스페이스 이름"
  type        = string
  default     = "vidi-infra"
}

variable "tfc_cloudflare_workspace" {
  description = "Cloudflare 코드(cloudflare/)를 실행할 워크스페이스 이름"
  type        = string
  default     = "vidi-infra-cloudflare"
}

# Auto Apply는 사람이 직접 시작한 실행에도 적용되어, 켜 두면 import plan을 확인하기 전에 apply된다.
variable "cloudflare_auto_apply" {
  description = "Cloudflare 워크스페이스의 자동 apply. 최초 import가 끝날 때까지만 false로 둔다"
  type        = bool
  default     = true
}

variable "github_owner" {
  description = "HCP Terraform GitHub App을 설치한 GitHub 조직"
  type        = string
  default     = "EWHA-VIDI"
}
