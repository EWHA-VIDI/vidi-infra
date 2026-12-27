# CI

PR을 올리면 GitHub Actions가 Terraform 코드를 검사한다. AWS에는 접속하지 않고, 파일을 고치지도 않는다.

| 순서 | 명령 | 잡는 것 |
| --- | --- | --- |
| 1 | `terraform fmt -check -recursive` | 들여쓰기, 정렬 |
| 2 | `terraform -chdir=terraform init -backend=false` 후 `terraform -chdir=terraform validate` | 문법 오류, 없는 변수나 속성 |
| 3 | `terraform -chdir=terraform test` (mock provider) | 팀 규칙 위반: RDS 공개, 무료 플랜 백업 한도, ARM·IMDS 설정, 버킷 공개, 수집기 manifest로 오는 알림, 배포 역할 조건·이름, 배포 문서 잠금 순서, compose의 `backend:8080`과 메모리 제한 |
| 4 | `tflint --init` 후 `tflint --recursive --config "$PWD/.tflint.hcl"` (AWS 규칙 포함) | 없는 인스턴스 타입, 쓰지 않는 변수 |

- fmt에서 실패하면 로컬에서 `terraform fmt -recursive`를 실행하고 다시 커밋한다.
- 실제 plan은 Terraform Cloud가 PR마다 실행한다. CI의 test는 AWS 없이 mock으로 plan을 만들어 규칙만 본다.
- 규칙을 바꿔야 해서 test가 막으면, AGENTS.md와 ADR을 먼저 확인하고 `terraform/tests/rules.tftest.hcl`을 같이 고친다.
- PR plan은 적용되지 않고, 머지 후 main에서 다시 만든 plan이 성공하면 바로 apply된다.
- 보안 검사(Trivy 등)는 리소스를 만든 뒤에 넣을지 정한다.
