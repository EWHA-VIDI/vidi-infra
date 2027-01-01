# 콘솔에서 만든 리소스를 state로 가져온다. 대상이 없으면 새로 만들지 않고 실패한다.
# 이관 뒤에도 남겨 둔다. state를 잃어도 기존 설정을 create로 덮어쓰지 않는다.
import {
  to = cloudflare_zero_trust_tunnel_cloudflared.main
  id = "${var.cloudflare_account_id}/${var.tunnel_id}"
}

import {
  to = cloudflare_zero_trust_tunnel_cloudflared_config.main
  id = "${var.cloudflare_account_id}/${var.tunnel_id}"
}

import {
  for_each = local.public_hostnames

  to = cloudflare_dns_record.public[each.key]
  id = "${var.cloudflare_zone_id}/${each.value.dns_record_id}"
}

import {
  for_each = var.zone_settings

  to = cloudflare_zone_setting.https[each.key]
  id = "${var.cloudflare_zone_id}/${each.key}"
}
