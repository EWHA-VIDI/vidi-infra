# VIDI Infra 작업 지침

VIDI 서비스가 함께 쓰는 AWS 리소스와 배포 설정을 관리한다. 앱 코드와 앱 이미지 빌드는 각 서비스 레포에서 관리한다.

## 작업 시작

- 변경 전에 `git status --short --branch`로 브랜치와 기존 변경을 확인한다.
- 브랜치, 커밋, PR은 [Git 컨벤션](docs/git-convention.md)을 따른다.

## 명령어

- 포맷: `terraform fmt -recursive`
- 문법 검사: `terraform validate`
- 변경 미리보기: `terraform plan`

## 꼭 지킬 규칙

### 적용

- `terraform apply`, `terraform destroy`, state 변경 명령은 사람이 plan을 확인하고 실행하거나 승인한다. AI는 실행하지 않는다.
- plan에 삭제나 교체(replace)가 있으면 멈추고, 대상과 이유를 PR에 적는다.
- AWS 콘솔에서 직접 바꾸지 않는다. 장애 대응으로 바꿨다면 바로 코드에 반영한다.

### 보안

- 비밀값, tfstate, tfvars, plan 파일을 커밋하지 않는다. 변수 이름과 등록 위치만 문서에 적는다.
- 공개 레포이므로 PR과 문서에 계정 ID, IP, 엔드포인트, plan 전문을 적지 않는다.
- IAM 권한은 필요한 작업과 리소스로 제한하고, 관리자 권한과 `*`를 편의로 쓰지 않는다.
- DB와 S3 버킷을 외부에 공개하지 않는다.
- GitHub Actions와 Terraform Cloud는 장기 AWS 키 대신 OIDC로 인증한다.

### 비용과 데이터

- NAT Gateway, ALB처럼 고정비가 드는 리소스는 팀과 먼저 상의한다.
- 댓글 데이터는 정해진 기한에 삭제해야 한다. 버전 관리, 백업, 스냅샷을 추가할 때 남는 사본의 삭제 방법도 정한다.

### 기록

- 실행하지 않은 검사나 확인하지 않은 배포를 완료로 적지 않는다.
- 되돌리기 어려운 결정은 이유와 대안을 `docs/adr/`에 남긴다.
