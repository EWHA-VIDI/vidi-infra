# 0005. 배포 파일과 배포 workflow는 vidi-infra에 두고 전용 SSM 문서로 배포한다

- 날짜: 2026-12-28
- 상태: 결정

## 배경

frontend와 backend는 각 레포에서 자기 서비스만 배포한다. 두 서비스는 같은 EC2에서 compose 하나로 실행되므로, compose 파일과 배포 스크립트를 어디에 두고 EC2에 명령을 어떻게 보낼지 정해야 했다.

## 결정

- compose 파일과 배포 스크립트는 이 레포의 `deploy/`에 둔다. Terraform이 두 파일을 서비스별 SSM 문서 `vidi-deploy-frontend`, `vidi-deploy-backend`에 넣는다.
- 배포 workflow도 이 레포의 `.github/workflows/deploy-service.yml` 하나에 둔다. frontend, backend 레포는 main push에서 자기 CI를 돌린 뒤 이 workflow를 `@main`으로 부른다. 이미지를 ECR에 올리고 자기 서비스 문서에 커밋 SHA만 넘긴다.
- 역할 ARN은 workflow가 조립하고, 계정 ID만 org secret `AWS_ACCOUNT_ID`(frontend, backend 레포에만 공개)로 둔다. 계정 ID는 자격 증명이 아니라 공개 로그에 남기지 않으려는 것이라 레포별로 나누지 않는다.
- GitHub Actions는 OIDC로 레포별 배포 역할을 받는다. 역할은 production Environment에서 실행한 job만 받을 수 있고, 자기 서비스 문서만 실행한다.
- 배포 결과는 CloudWatch 로그 그룹 `/vidi/deploy`에서 읽는다. `ssm:ListCommandInvocations`는 계정 전체 명령 결과를 보여 줘서 쓰지 않는다.
- 비밀값은 Parameter Store `/vidi/prod/` 아래에 두고, 배포할 때 EC2가 읽어 env 파일로 쓴다.
- backend env는 두 경로를 합쳐 만든다. `/vidi/prod/infra/`는 Terraform이 만든 리소스 값(DB 호스트, 버킷, 큐 URL)으로 apply 때 자동으로 생기고 바뀌고 지워진다. `/vidi/prod/backend/`는 사람이 넣는 비밀값과 앱 설정이다. 같은 키가 양쪽에 있으면 배포를 멈춘다. 필수 키 목록은 그대로 vidi-backend `.env.example`이 정한다.

## 검토한 대안

- **각 레포가 compose 파일을 나눠 갖기**: 서버 하나의 설정이 두 레포에 흩어지고, 한쪽 변경이 다른 서비스에 영향을 준다.
- **각 레포가 배포 workflow를 따로 갖기**: 레포만 보고 배포를 이해할 수 있지만 두 파일이 거의 같다. 서버 스크립트와 결과 형식을 바꿀 때마다 세 레포를 같이 고쳐야 해서 어긋나기 쉽다.
- **배포 workflow를 커밋 SHA로 고정해 부르기**: 외부 코드가 바뀌는 것을 막을 때 쓴다. 같은 팀이 관리하고 main을 PR로만 바꾸므로, 고칠 때마다 두 레포 PR이 더 생기는 비용이 크다.
- **`AWS-RunShellScript`로 명령 보내기**: 만들 게 없지만 배포 역할이나 workflow가 털리면 서버에서 어떤 명령이든 실행할 수 있다.
- **GHCR**: push는 쉽지만 EC2에 GitHub 토큰을 두어야 한다. ECR은 EC2 역할 권한만으로 받는다.
- **인프라 값도 사람이 `/vidi/prod/backend/`에 복사**: 만들 게 없지만, 리소스를 다시 만들어 값이 바뀌거나 리소스를 지웠을 때 사람이 놓치기 쉽다.
- **Terraform이 `/vidi/prod/backend/`에 직접 쓰기**: 경로는 하나지만 사람이 넣은 값과 섞여, 어느 값을 누가 관리하는지 구분되지 않는다.
- **DB 접속 URL 전체를 Terraform이 만들기**: backend 수정이 없지만 JDBC 드라이버 옵션이 이 레포에 들어온다. 호스트만 넘기고 URL은 backend가 조립한다.
- **GitHub Secrets에서 비밀값 전달**: 서버로 넘기는 과정에서 명령 기록에 남는다.

## 감수할 점

- 배포 스크립트를 바꾸려면 이 레포 PR과 apply가 필요하다. 배포 workflow는 main에 머지하는 즉시 다음 배포부터 적용된다.
- 배포가 실패하면 frontend, backend 담당도 이 레포의 workflow를 봐야 한다.
- 한 서비스씩 컨테이너를 바꾸므로 배포 중 몇 초 끊길 수 있다.
- GitHub OIDC 공급자는 계정에 하나뿐이라 이미 있는 것을 같이 쓴다. 허용 범위는 역할마다 sub 조건으로 나뉘지만, 공급자가 지워지면 배포가 멈춘다.
