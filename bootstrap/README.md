# bootstrap

Terraform Cloud가 `terraform/`을 실행하는 데 필요한 것을 만든다. 메인 워크스페이스가 이 역할로 돌아가므로, 여기는 사람이 로컬에서 한 번 apply한다.

- AWS: Terraform Cloud OIDC 공급자, 읽기 역할 `vidi-terraform-cloud-plan`(PR plan), 쓰기 역할 `vidi-terraform-cloud-apply`, 권한 경계 `vidi-boundary`
- Terraform Cloud: 워크스페이스(작업 폴더 `terraform`, Auto Apply 끔), AWS 동적 자격 증명 변수

## 실행

1. Terraform Cloud 조직에 GitHub App을 연결하고 설치 ID(`ghain-...`)를 확인한다.
2. `terraform.tfvars`에 `tfc_organization`, `github_app_installation_id`를 적는다(커밋하지 않음).
3. AWS 관리자 자격 증명과 `TFE_TOKEN`을 환경변수로 두고 `terraform init`, `terraform apply`.

state는 로컬 파일이다. 커밋하지 않고 잃어버리면 `terraform import`로 다시 연결한다. 비밀값은 들어 있지 않다.
