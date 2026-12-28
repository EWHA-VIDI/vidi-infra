variable "tfc_organization" {
  description = "Terraform Cloud 조직 이름"
  type        = string
}

variable "tfc_project" {
  description = "워크스페이스를 둘 Terraform Cloud 프로젝트 이름"
  type        = string
  default     = "Default Project"
}

variable "tfc_workspace" {
  description = "메인 코드(terraform/)를 실행할 워크스페이스 이름"
  type        = string
  default     = "vidi-infra"
}

variable "github_app_installation_id" {
  description = "Terraform Cloud GitHub App 설치 ID(ghain-...). 조직 설정 > VCS Providers에서 확인한다"
  type        = string
}
