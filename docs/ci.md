# CI

PR을 올리면 GitHub Actions가 Terraform 코드를 검사한다. AWS에는 접속하지 않고, 파일을 고치지도 않는다.

| 순서 | 명령 | 잡는 것 |
| --- | --- | --- |
| 1 | `terraform fmt -check -recursive` | 들여쓰기, 정렬 |
| 2 | `terraform -chdir=terraform init -backend=false` 후 `terraform -chdir=terraform validate` | 문법 오류, 없는 변수나 속성 |
| 3 | `tflint --init` 후 `tflint --recursive --config "$PWD/.tflint.hcl"` (AWS 규칙 포함) | 없는 인스턴스 타입, 쓰지 않는 변수 |

- fmt에서 실패하면 로컬에서 `terraform fmt -recursive`를 실행하고 다시 커밋한다.
- plan은 Terraform Cloud가 PR마다 실행하므로 CI에 넣지 않는다.
- 보안 검사(Trivy 등)는 리소스를 만든 뒤에 넣을지 정한다.
