# bootstrap

HCP Terraform이 `terraform/`을 실행하는 데 필요한 것을 만든다. 메인 워크스페이스가 이 역할로 돌아가므로, 여기는 사람이 로컬에서 한 번 apply한다.

- AWS: HCP Terraform OIDC 공급자, 읽기 역할 `vidi-terraform-plan`(PR plan), 쓰기 역할 `vidi-terraform-apply`, 권한 경계 `vidi-boundary`
- HCP Terraform: 워크스페이스(작업 폴더 `terraform`, `terraform/`·`deploy/`가 바뀐 main 커밋의 plan을 자동 apply), AWS 동적 자격 증명 변수
- HCP Terraform: `cloudflare/`용 워크스페이스(PR plan, main 커밋의 plan을 자동 apply, AWS 권한 없음). 처음 만들 때는 [이관 절차](../docs/cloudflare-import.md)대로 `terraform.tfvars`에 `cloudflare_auto_apply = false`를 넣고, 변수는 사람이 넣는다.

## 실행

1. GitHub에서 Terraform Cloud 앱을 EWHA-VIDI 조직에 설치하고 `vidi-infra` 접근을 허용한다. HCP Terraform 계정 설정의 Tokens에서 GitHub App 연결도 해 둔다.
2. `terraform.tfvars`에 `tfc_organization`을 적는다(커밋하지 않음).
3. AWS 관리자 자격 증명과 `TFE_TOKEN`을 환경변수로 두고 `terraform init`, `terraform apply`. GitHub App 설치 조회는 개인 권한으로 하므로 `TFE_TOKEN`은 조직·팀 토큰이 아니라 사용자 토큰이어야 한다.

이 폴더는 워크스페이스가 보지 않는다. 여기를 고쳐 머지해도 자동으로 반영되지 않으니 사람이 다시 apply한다.

state는 로컬 파일이다. 커밋하지 않고 잃어버리면 `terraform import`로 다시 연결한다. 비밀값은 들어 있지 않다.
