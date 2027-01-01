locals {
  public_hostnames = { for h in var.public_hostnames : h.hostname => h }
}

# tunnel_secret과 터널 토큰 data source를 쓰지 않는다. 쓰면 터널 비밀값이 state에 남는다.
resource "cloudflare_zero_trust_tunnel_cloudflared" "main" {
  account_id = var.cloudflare_account_id
  name       = var.tunnel_name
  # 콘솔에서 만든 원격 관리 터널. provider 기본값은 local이고, 이 값을 바꾸면 터널이 교체된다.
  config_src = "cloudflare"

  # 터널을 다시 만들면 토큰이 바뀌어 사이트가 끊긴다.
  lifecycle {
    prevent_destroy = true
  }
}

resource "cloudflare_zero_trust_tunnel_cloudflared_config" "main" {
  account_id = var.cloudflare_account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.main.id

  config = {
    ingress = concat(
      [for h in var.public_hostnames : {
        hostname = h.hostname
        # compose의 frontend 서비스 이름과 포트
        service = "http://frontend:80"
      }],
      # cloudflared는 마지막에 도메인 없는 규칙이 있어야 실행된다.
      [{
        hostname = null
        service  = "http_status:404"
      }],
    )
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "cloudflare_dns_record" "public" {
  for_each = local.public_hostnames

  zone_id = var.cloudflare_zone_id
  name    = each.value.hostname
  type    = "CNAME"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.main.id}.cfargotunnel.com"
  proxied = true
  # 프록시를 켠 레코드의 TTL은 자동(1)만 쓸 수 있다.
  ttl     = 1
  comment = each.value.dns_comment

  lifecycle {
    prevent_destroy = true
  }
}

resource "cloudflare_zone_setting" "https" {
  for_each = var.zone_settings

  zone_id    = var.cloudflare_zone_id
  setting_id = each.key
  value      = each.value
}
