# VIDI Infra 작업 지침

VIDI가 함께 쓰는 AWS 리소스와 배포 설정을 관리한다. 앱 코드와 이미지 빌드는 각 서비스 레포에 있다. 브랜치, 커밋, PR은 [Git 컨벤션](docs/git-convention.md)을 따른다.

## 팀 규칙

- `terraform apply`, `destroy`, state 변경은 사람만 한다. AI는 실행하지 않는다.
- 공개 레포다. PR과 문서에 계정 ID, IP, 엔드포인트, plan 전문을 적지 않는다.
- NAT Gateway, ALB처럼 고정비가 드는 리소스는 팀과 먼저 상의한다.
- 되돌리기 어렵거나 대안이 여럿이던 결정은 [ADR](docs/adr/README.md)로 남긴다. 기존 결정을 바꾸기 전에 먼저 읽는다.

## 주의할 점

### 다른 레포와 맞물린 값

- **compose 서비스 이름 `backend`와 포트 8080을 바꾸지 않는다.** vidi-frontend의 `nginx.conf`가 이 주소로 API를 넘긴다.
- **backend 컨테이너에 메모리 제한을 건다.** 이미지가 `MaxRAMPercentage=75`로 실행되어, 제한이 없으면 힙이 EC2 전체 메모리의 75%까지 커진다.
- **EC2의 CPU 아키텍처를 바꾸면 frontend, backend 이미지의 빌드 플랫폼도 같이 바꾼다.** 다르면 컨테이너가 뜨지 않는다.
- **backend 운영 필수 환경변수 목록은 vidi-backend `.env.example`이다.** 배포 workflow가 그 커밋의 `scripts/prod-env-keys.sh`를 실행해 키를 받고, Parameter Store에 하나라도 없으면 배포 전에 멈춘다. 이 레포에는 목록도, 읽는 규칙도 두지 않는다.
- **Terraform이 만든 값은 `/vidi/prod/infra/`에, 사람이 넣는 값은 `/vidi/prod/backend/`에 둔다.** 배포 스크립트가 두 경로를 합쳐 backend env를 만들고, 같은 키가 양쪽에 있으면 멈춘다. infra 값의 키 이름(`terraform/parameters.tf`)을 바꾸면 vidi-backend `.env.example`도 같이 바꾼다. 이 경로는 PR plan 역할이 읽으므로 비밀값을 넣지 않는다. 사람이 넣는 절차는 [Parameter Store 값 넣기](docs/parameter-store.md)에 있다.
- **S3 알림을 `manifest.json` 접미사로만 거르지 않는다.** 수집기가 `runs/` 아래 체크포인트에도 같은 이름의 파일을 올려서, 적재 대상이 아닌 메시지가 SQS로 들어간다.
- **Colab 권한은 업로드만으로 부족하다.** 수집기가 List, Get, Put과 잠금 파일(`runs/control/schema_v1/collector.lock`)의 Delete를 쓴다.

### Terraform과 AWS

- **`aws_s3_bucket_notification`은 버킷당 하나만 둔다.** 하나 더 만들면 기존 알림을 덮어쓴다.
- **최신 AMI를 조회해서 쓰면 `ignore_changes = [ami]`를 넣는다.** 없으면 새 AMI가 나올 때 EC2가 교체된다.
- **실행 중인 EC2의 `user_data`를 고치지 않는다.** 기본 설정에서는 서버가 재시작되고 바뀐 스크립트는 다시 실행되지 않는다.
- **GitHub Environment는 배포 워크플로보다 먼저 만든다.** 없으면 브랜치 제한이 없는 Environment가 자동으로 생긴다.
- **GitHub OIDC 공급자를 Terraform으로 만들거나 지우지 않는다.** 계정에 URL당 하나뿐이고 이미 있는 것을 같이 쓰므로 `deploy.tf`는 data로 참조한다. 지우면 같은 계정의 다른 배포도 멈춘다.
- **`deploy-service.yml`은 frontend, backend가 `@main`으로 부른다.** main에 머지하면 다음 배포부터 바로 적용되고, 역할 이름(`vidi-deploy-<서비스>`)을 바꾸면 배포가 깨진다.
- **배포 역할의 신뢰 조건은 불변 `sub` 형식(`repo:조직@ID/레포@ID:environment:production`)으로 쓴다.** 예전 형식으로 쓰면 `AssumeRoleWithWebIdentity`가 거부된다.
- **Git Bash에서 `/vidi/...` 같은 인자를 넘길 때 `MSYS_NO_PATHCONV=1`을 붙인다.** 없으면 Windows 경로로 바뀐다.
