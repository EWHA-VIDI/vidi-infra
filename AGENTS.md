# VIDI Infra 작업 지침

VIDI가 함께 쓰는 AWS 리소스와 배포 설정을 관리한다. 앱 코드와 이미지 빌드는 각 서비스 레포에 있다. 브랜치, 커밋, PR은 [Git 컨벤션](docs/git-convention.md)을 따른다.

## 팀 규칙

- `terraform apply`, `destroy`, state 변경은 사람만 한다. AI는 실행하지 않는다.
- 공개 레포다. PR과 문서에 계정 ID, IP, 엔드포인트, plan 전문을 적지 않는다.
- NAT Gateway, ALB처럼 고정비가 드는 리소스는 팀과 먼저 상의한다.
- 되돌리기 어렵거나 대안이 여럿이던 결정은 [ADR](docs/adr/README.md)로 남긴다. 기존 결정을 바꾸기 전에 먼저 읽는다.

## 주의할 점

겪은 문제나 일부러 이렇게 둔 설정만 적는다. 해결한 PR에서 증상, 이유, 관련 파일을 한 줄로 추가한다.

- Cloudflare 터널의 `tunnel_secret`과 터널 토큰 data source를 Terraform에 쓰지 않는다. 터널 비밀값이 state에 남는다. `config_src = "cloudflare"`도 지우거나 바꾸지 않는다. 기본값이 `local`이라 원격 설정이 꺼지거나 터널이 교체될 수 있다(`cloudflare/main.tf`).
- `cloudflare/imports.tf`를 지우지 않는다. state를 잃었을 때 import 대신 create가 계획되고, 터널 라우팅은 create도 기존 설정을 덮어쓴다.
- compose 서비스 이름 `backend`와 포트 8080을 바꾸지 않는다. vidi-frontend의 `nginx.conf`가 이 주소로 API를 넘긴다.
- backend 컨테이너에 메모리 제한을 건다. 이미지가 `MaxRAMPercentage=75`로 실행되어, 제한이 없으면 힙이 EC2 전체 메모리의 75%까지 커진다.
- S3 알림을 `manifest.json` 접미사로만 거르지 않는다. 수집기가 `runs/` 아래 체크포인트에도 같은 이름의 파일을 올린다.
- Colab 권한에서 Delete를 빼지 않는다. 수집기가 잠금 파일(`runs/control/schema_v1/collector.lock`)을 지울 때 쓴다.
