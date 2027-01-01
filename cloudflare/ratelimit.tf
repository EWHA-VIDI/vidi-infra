# BE는 계정별로만 로그인 시도를 세므로, 여러 계정을 번갈아 시도하는 요청은 여기서 IP별로 막는다.
resource "cloudflare_ruleset" "rate_limit" {
  zone_id = var.cloudflare_zone_id
  name    = "vidi-rate-limit"
  kind    = "zone"
  # 영역마다 이 단계의 ruleset은 하나뿐이라 다른 요청 제한도 아래 rules에 추가한다.
  phase = "http_ratelimit"

  rules = [{
    ref         = "login_per_ip"
    description = "로그인 API IP별 요청 제한"
    # 무료 플랜은 조건에 경로만 쓸 수 있어 메서드로 거르지 않는다. 로그인 경로는 POST만 받는다.
    expression = "(http.request.uri.path eq \"/api/auth/login\")"
    action     = "block"
    ratelimit = {
      characteristics = ["cf.colo.id", "ip.src"]
      # 무료 플랜은 집계와 차단 시간을 10초로만 쓸 수 있다.
      period              = 10
      requests_per_period = 5
      mitigation_timeout  = 10
    }
  }]
}
