# 공개 레포라 실제 값은 HCP Terraform 워크스페이스에 넣는다.
# 확인하지 않은 값으로 덮어쓰지 않도록 기본값을 두지 않는다.
variable "cloudflare_account_id" {
  description = "터널이 있는 Cloudflare 계정 ID"
  type        = string
}

variable "cloudflare_zone_id" {
  description = "도메인의 Cloudflare 영역(Zone) ID"
  type        = string
}

variable "tunnel_id" {
  description = "가져올 기존 터널 ID"
  type        = string
}

variable "tunnel_name" {
  description = "콘솔에 표시된 기존 터널 이름"
  type        = string
}

variable "public_hostnames" {
  description = "frontend로 연결된 도메인과 DNS 레코드 ID. 콘솔의 라우팅 순서대로 적는다"
  type = list(object({
    hostname      = string
    dns_record_id = string
    dns_comment   = optional(string)
  }))

  validation {
    condition     = length(var.public_hostnames) > 0
    error_message = "도메인이 하나 이상 있어야 한다. 비우면 사이트로 가는 라우팅이 사라진다."
  }
}

variable "zone_settings" {
  description = "HTTPS와 TLS 설정의 현재 값. 여기에 없는 설정은 Terraform이 관리하지 않는다"
  type        = map(string)

  validation {
    condition = length(setsubtract(keys(var.zone_settings), [
      "always_use_https",
      "automatic_https_rewrites",
      "min_tls_version",
      "ssl",
      "tls_1_3",
    ])) == 0
    error_message = "always_use_https, automatic_https_rewrites, min_tls_version, ssl, tls_1_3만 넣을 수 있다. HSTS(security_header)는 관리하지 않는다."
  }

  validation {
    condition     = length(setsubtract(["always_use_https", "min_tls_version"], keys(var.zone_settings))) == 0
    error_message = "always_use_https와 min_tls_version은 콘솔의 현재 값을 확인해 넣어야 한다."
  }
}
