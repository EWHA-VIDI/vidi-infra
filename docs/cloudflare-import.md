# Cloudflare 이관 절차

콘솔에서 만든 Cloudflare 설정을 Terraform state로 가져온다. 최초 이관은 전부 사람이 실행하고, 끝난 뒤 main 자동 apply를 켠다. 이유는 [ADR 0007](adr/0007-manage-cloudflare-with-terraform.md)에 있다.

순서를 바꾸지 않는다. Auto Apply는 사람이 직접 시작한 실행에도 적용되므로, 먼저 켜면 import plan을 확인하기 전에 apply된다.

1. 이 코드를 main에 머지한다. 워크스페이스가 없어 아무것도 실행되지 않는다.
2. Auto Apply를 끈 워크스페이스를 만들고 이관용 토큰을 넣는다.
3. import만 있는 plan인지 확인하고 승인한다.
4. 변경이 없는지 확인한 뒤 변경용 토큰으로 바꾸고 Auto Apply를 켠다.

4가 끝날 때까지 `cloudflare/`를 바꾸는 다른 PR은 머지하지 않는다. 그 사이에도 PR plan은 돌 수 있지만 state를 바꾸지 않고 이관용 토큰만 쓴다. 첫 배포가 끝나고 사이트가 정상일 때 시작한다. 값과 plan 내용은 공개 레포, PR, Jira에 적지 않는다.

## 1. 콘솔에서 현재 값 확인

추정하지 말고 화면에 보이는 값을 적는다.

- [ ] 터널 이름과 ID, 설정 방식이 원격 관리(Cloudflare)인지. 로컬 관리(YAML)면 여기서 멈춘다.
- [ ] 터널 라우팅: 도메인 목록과 순서, 대상이 모두 `http://frontend:80`인지, 경로나 추가 옵션이 있는지, 마지막 규칙이 `http_status:404`인지
- [ ] DNS: 각 도메인이 터널을 가리키는 CNAME이고 프록시가 켜져 있는지, 레코드 ID와 코멘트
- [ ] SSL/TLS: Always Use HTTPS, 최소 TLS 버전. 관리할 것만 추가로 암호화 모드, TLS 1.3, Automatic HTTPS Rewrites

레코드 ID는 대시보드의 감사 로그나 DNS 레코드 조회 API에서 확인한다. 암호화 모드를 Cloudflare가 자동으로 정하고 있으면 `ssl`은 넣지 않는다.

코드와 다른 구성이 있으면 콘솔을 고치지 말고 코드를 현재 구성에 맞추는 PR을 먼저 올린다.

## 2. API 토큰 만들기

Global API Key는 쓰지 않는다. 대상 계정과 영역(Zone)을 하나씩만 지정하고 만료일을 둔다.

| 토큰 | 권한 | 쓰는 때 |
| --- | --- | --- |
| 이관용 | Account / Cloudflare Tunnel / Read, Zone / DNS / Read, Zone / Zone Settings / Read | import |
| 변경용 | 위 세 항목의 Edit, Zone / WAF / Edit | 이관 뒤 자동 apply |

import는 Cloudflare 설정을 읽기만 하므로 이관용 토큰으로 충분하다. plan을 잘못 승인해도 쓰기 요청이 거부된다. 요청 제한 ruleset(`cloudflare/ratelimit.tf`)은 import하지 않고 이관 뒤 변경용 토큰의 자동 apply로 새로 만든다.

### 토큰을 쓸 수 있는 범위

PR plan은 PR의 코드를 리뷰 전에 워크스페이스 토큰으로 실행한다. 이 레포에 브랜치를 올릴 수 있는 사람은 모두 토큰의 권한을 쓸 수 있다고 본다.

- AWS 역할과 달리 plan과 apply가 같은 `CLOUDFLARE_API_TOKEN`을 쓴다. 변경용 토큰을 넣으면 PR plan도 쓰기 권한을 갖고, 터널 토큰도 조회할 수 있다.
- 레포 쓰기 권한과 워크스페이스 접근은 신뢰하는 팀원에게만 준다. fork에서 올린 PR은 plan이 돌지 않는다.
- 표에 없는 권한을 더하거나 다른 영역을 포함하지 않는다.
- 유출이 의심되면 API 토큰을 폐기하고, 변경용이었다면 터널 토큰도 다시 발급해 Parameter Store의 값을 바꾸고 재배포한다.

## 3. 워크스페이스와 변수

1. `bootstrap/terraform.tfvars`(커밋하지 않음)에 `cloudflare_auto_apply = false`를 적고 [bootstrap](../bootstrap/README.md)을 apply해 `vidi-infra-cloudflare` 워크스페이스를 만든다. plan에 이 워크스페이스 추가 말고 다른 변경이 있으면 멈춘다. 6을 하기 전에 이 줄을 지우고 apply하면 Auto Apply가 켜진다.
2. 워크스페이스 설정에서 Auto Apply가 꺼져 있는지 확인한다.
3. 워크스페이스에 변수를 넣는다.

| 이름 | 종류 | 값 |
| --- | --- | --- |
| `CLOUDFLARE_API_TOKEN` | Environment, Sensitive | 이관용 토큰 |
| `cloudflare_account_id` | Terraform | 계정 ID |
| `cloudflare_zone_id` | Terraform | 영역 ID |
| `tunnel_id` | Terraform | 터널 ID |
| `tunnel_name` | Terraform | 콘솔의 터널 이름 그대로 |
| `public_hostnames` | Terraform, HCL | 라우팅 순서대로 적은 도메인 목록 |
| `zone_settings` | Terraform, HCL | 1에서 확인한 값 |

`TUNNEL_TOKEN`은 넣지 않는다. HCL 변수의 형식은 다음과 같다.

```hcl
# public_hostnames. dns_comment는 콘솔에 코멘트가 있을 때만 적는다.
[
  { hostname = "<도메인>", dns_record_id = "<레코드 ID>", dns_comment = "<코멘트>" },
]

# zone_settings. 키는 setting_id, 값은 문자열이다.
{
  always_use_https = "<on 또는 off>"
  min_tls_version  = "<1.0, 1.1, 1.2, 1.3 중 현재 값>"
}
```

## 4. import

1. Auto Apply가 꺼져 있고 이관용 토큰이 들어 있는지 다시 확인하고, 워크스페이스에서 main 기준 실행을 직접 시작한다.
2. 요약이 `N to import, 0 to add, 0 to change, 0 to destroy`인지 확인한다. N은 `2 + 도메인 수 + zone_settings 항목 수`다.
3. add, change, destroy, replace가 하나라도 있으면 승인하지 않고 Discard한다. 1의 값과 비교해 변수나 코드를 고친 뒤 다시 plan한다.
4. 사람이 승인해 apply한다.

## 5. 확인

- [ ] plan을 다시 실행하면 변경이 없다.
- [ ] 콘솔의 터널 ID가 그대로이고 상태가 정상(Healthy)이다.
- [ ] 사이트가 HTTPS로 열리고, HTTP로 접속한 결과와 `/api` 응답이 이관 전과 같다.
- [ ] state에서 터널의 `tunnel_secret`이 비어 있다.

`cloudflare/imports.tf`는 지우지 않는다. 이미 가져온 리소스에는 영향이 없고, state를 잃었을 때 create 대신 import가 계획되게 한다. 터널 라우팅은 create도 기존 설정을 덮어쓰므로, 이관 뒤 PR plan에 예상하지 못한 add가 있으면 머지하지 않는다.

## 6. 자동 적용 켜기

5가 모두 끝난 뒤에만 진행한다.

1. `CLOUDFLARE_API_TOKEN`을 변경용 토큰으로 바꾸고 이관용 토큰은 폐기한다. 이관용을 그대로 두면 PR plan은 되지만 설정을 바꾸는 apply는 실패한다.
2. `terraform.tfvars`에서 `cloudflare_auto_apply` 줄을 지우고 bootstrap을 다시 apply한다. plan의 변경은 이 워크스페이스의 `auto_apply`가 `true`로 바뀌는 것뿐이어야 한다.

이후 `cloudflare/`를 바꾸는 PR은 PR plan에서 add, change, destroy를 확인하고 머지한다. 머지하면 main에서 다시 만든 plan이 바로 apply된다. HCP 변수만 바꿀 때는 PR이 없고, 직접 시작한 실행이 바로 apply되므로 Plan only로 먼저 확인한다.

## 되돌리기

import는 state만 바꾸므로 사이트에 영향이 없다. 관리를 그만두려면 리소스 블록을 지우면서 `removed` 블록에 `lifecycle { destroy = false }`를 넣는다. 리소스 블록만 지우면 터널, 라우팅, DNS는 실제로 삭제하려 한다(HTTPS·TLS 설정은 state에서만 빠진다). import 블록도 같이 지운다.
