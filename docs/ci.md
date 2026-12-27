# CI

PR을 올리면 GitHub Actions가 Terraform 코드를 검사한다. AWS에는 접속하지 않고, 파일을 고치지도 않는다.

| 순서 | 명령 | 잡는 것 |
| --- | --- | --- |
| 1 | `terraform fmt -check -recursive` | 들여쓰기, 정렬 |
| 2 | `terraform -chdir=terraform init -backend=false` 후 `terraform -chdir=terraform validate` | 문법 오류, 없는 변수나 속성 |
| 3 | `terraform -chdir=terraform test` (mock provider) | AGENTS.md·ADR의 팀 규칙 위반 |
| 4 | `tflint --init` 후 `tflint --recursive --config "$PWD/.tflint.hcl"` (AWS 규칙 포함) | 없는 인스턴스 타입, 쓰지 않는 변수 |

- fmt에서 실패하면 로컬에서 `terraform fmt -recursive`를 실행하고 다시 커밋한다.
- 실제 plan은 Terraform Cloud가 PR마다 실행한다.
- 규칙을 바꿀 때는 `terraform/tests/rules.tftest.hcl`도 같이 고친다.
- PR plan은 적용되지 않고, 머지 후 main에서 다시 만든 plan이 성공하면 바로 apply된다.
- 보안 검사(Trivy 등)는 리소스를 만든 뒤에 넣을지 정한다.
