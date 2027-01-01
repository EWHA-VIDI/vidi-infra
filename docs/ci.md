# CI

PR을 올리면 GitHub Actions가 Terraform 코드를 검사한다. AWS에는 접속하지 않고, 파일을 고치지도 않는다.

| 순서 | 명령 | 잡는 것 |
| --- | --- | --- |
| 1 | `terraform fmt -check -recursive` | 들여쓰기, 정렬 |
| 2 | `terraform -chdir=terraform init -backend=false` 후 `terraform -chdir=terraform validate` | 문법 오류, 없는 변수나 속성 |
| 3 | `tflint --init` 후 `tflint --recursive --config "$PWD/.tflint.hcl"` (AWS 규칙 포함) | 없는 인스턴스 타입, 쓰지 않는 변수 |

- fmt에서 실패하면 로컬에서 `terraform fmt -recursive`를 실행하고 다시 커밋한다.
- plan은 HCP Terraform이 PR마다 실행하므로 CI에 넣지 않는다. PR plan은 적용되지 않고, 머지 후 main에서 다시 만든 plan이 성공하면 바로 apply된다.
- 보안 검사(Trivy 등)는 리소스를 만든 뒤에 넣을지 정한다.
- `cloudflare/`도 같은 방식으로 init, validate한다. PR plan과 머지 뒤 apply는 전용 워크스페이스에서 돈다([ADR 0007](adr/0007-manage-cloudflare-with-terraform.md)). 최초 이관 전에는 워크스페이스나 변수가 없어 PR plan이 없거나 실패한다.
