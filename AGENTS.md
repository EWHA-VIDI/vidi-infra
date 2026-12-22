# VIDI Infra 작업 지침

VIDI 서비스가 함께 쓰는 AWS 리소스와 배포 설정을 관리한다. 앱 코드와 이미지 빌드는 각 서비스 레포에서 관리한다. 브랜치, 커밋, PR은 [Git 컨벤션](docs/git-convention.md)을 따른다.

- `terraform apply`, `destroy`, state 변경은 사람만 한다. AI는 실행하지 않는다.
- plan에 삭제나 교체(replace)가 있으면 멈추고, 대상과 이유를 PR에 적는다.
- AWS 콘솔에서 직접 바꾸지 않는다. 장애 대응으로 바꿨다면 바로 코드에 반영한다.
- 공개 레포이므로 PR과 문서에 계정 ID, IP, 엔드포인트, plan 전문을 적지 않는다.
- GitHub Actions와 Terraform Cloud는 장기 AWS 키 대신 OIDC로 인증한다.
- NAT Gateway, ALB처럼 고정비가 드는 리소스는 팀과 먼저 상의한다.
- 댓글 데이터는 정해진 기한에 삭제해야 한다. 버전 관리, 백업, 스냅샷을 추가할 때 남는 사본의 삭제 방법도 정한다.
- 되돌리기 어려운 결정은 이유와 대안을 `docs/adr/`에 남긴다.
