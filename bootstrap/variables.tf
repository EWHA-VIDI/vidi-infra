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

variable "github_owner" {
  description = "HCP Terraform GitHub App을 설치한 GitHub 조직"
  type        = string
  default     = "EWHA-VIDI"
}
