# VIDI Infra 작업 지침

VIDI가 함께 쓰는 AWS 리소스와 배포 설정을 관리한다. 앱 코드와 이미지 빌드는 각 서비스 레포에 있다. 브랜치, 커밋, PR은 [Git 컨벤션](docs/git-convention.md)을 따른다.

## 팀 규칙

- `terraform apply`, `destroy`, state 변경은 사람만 한다. AI는 실행하지 않는다.
- 공개 레포다. PR과 문서에 계정 ID, IP, 엔드포인트, plan 전문을 적지 않는다.
- NAT Gateway, ALB처럼 고정비가 드는 리소스는 팀과 먼저 상의한다.
- 되돌리기 어렵거나 대안이 여럿이던 결정은 [ADR](docs/adr/README.md)로 남긴다. 기존 결정을 바꾸기 전에 먼저 읽는다.

## 주의할 점

겪은 문제나 일부러 이렇게 둔 설정만 적는다. 해결한 PR에서 증상, 이유, 관련 파일을 한 줄로 추가한다.

- compose 서비스 이름 `backend`와 포트 8080을 바꾸지 않는다. vidi-frontend의 `nginx.conf`가 이 주소로 API를 넘긴다.
- backend 컨테이너에 메모리 제한을 건다. 이미지가 `MaxRAMPercentage=75`로 실행되어, 제한이 없으면 힙이 EC2 전체 메모리의 75%까지 커진다.
- S3 알림을 `manifest.json` 접미사로만 거르지 않는다. 수집기가 `runs/` 아래 체크포인트에도 같은 이름의 파일을 올린다.
- Colab 권한에서 Delete를 빼지 않는다. 수집기가 잠금 파일(`runs/control/schema_v1/collector.lock`)을 지울 때 쓴다.
- backend 운영 필수 환경변수 목록을 이 레포에 두지 않는다. 배포 workflow가 vidi-backend의 `scripts/prod-env-keys.sh`로 `.env.example`에서 읽고, Parameter Store에 하나라도 없으면 배포 전에 멈춘다.
- Terraform이 만든 값은 `/vidi/prod/infra/`에, 사람이 넣는 값은 `/vidi/prod/backend/`에 둔다. 같은 키가 양쪽에 있으면 배포가 멈춘다. infra 키 이름(`terraform/parameters.tf`)을 바꾸면 vidi-backend `.env.example`도 같이 바꾼다.
- `/vidi/prod/infra/`에 비밀값을 넣지 않는다. PR plan 역할이 이 경로를 읽는다.
- GitHub OIDC 공급자를 Terraform으로 만들거나 지우지 않는다. 계정에 하나뿐이라 `terraform/deploy.tf`는 data로 참조한다. 지우면 같은 계정의 다른 배포도 멈춘다.
- `deploy-service.yml`과 배포 역할 이름(`vidi-deploy-<서비스>`)을 바꿀 때 조심한다. frontend, backend가 `@main`으로 불러서 머지하면 다음 배포부터 바로 적용된다.
- 배포 역할의 신뢰 조건은 불변 `sub` 형식(`repo:조직@ID/레포@ID:environment:production`)으로 쓴다. 예전 형식이면 `AssumeRoleWithWebIdentity`가 거부된다.
