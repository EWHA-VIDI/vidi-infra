# 0005. 배포 파일은 vidi-infra에 두고 전용 SSM 문서로 배포한다

- 날짜: 2026-12-28
- 상태: 결정

## 배경

frontend와 backend는 각 레포에서 자기 서비스만 배포한다. 두 서비스는 같은 EC2에서 compose 하나로 실행되므로, compose 파일과 배포 스크립트를 어디에 두고 EC2에 명령을 어떻게 보낼지 정해야 했다.

## 결정

- compose 파일과 배포 스크립트는 이 레포의 `deploy/`에 둔다. Terraform이 두 파일을 서비스별 SSM 문서 `vidi-deploy-frontend`, `vidi-deploy-backend`에 넣는다.
- 각 레포의 배포 workflow는 main push에서 CI를 다시 돌려 통과하면 이미지를 ECR에 올리고, 자기 서비스 문서에 커밋 SHA만 넘긴다.
- GitHub Actions는 OIDC로 레포별 배포 역할을 받는다. 역할은 production Environment에서 실행한 job만 받을 수 있고, 자기 서비스 문서만 실행한다.
- 배포 결과는 CloudWatch 로그 그룹 `/vidi/deploy`에서 읽는다. `ssm:ListCommandInvocations`는 계정 전체 명령 결과를 보여 줘서 쓰지 않는다.
- 비밀값은 Parameter Store `/vidi/prod/` 아래에 두고, 배포할 때 EC2가 읽어 env 파일로 쓴다.

## 검토한 대안

- **각 레포가 compose 파일을 나눠 갖기**: 서버 하나의 설정이 두 레포에 흩어지고, 한쪽 변경이 다른 서비스에 영향을 준다.
- **`AWS-RunShellScript`로 명령 보내기**: 만들 게 없지만 배포 역할이나 workflow가 털리면 서버에서 어떤 명령이든 실행할 수 있다.
- **GHCR**: push는 쉽지만 EC2에 GitHub 토큰을 두어야 한다. ECR은 EC2 역할 권한만으로 받는다.
- **GitHub Secrets에서 비밀값 전달**: 서버로 넘기는 과정에서 명령 기록에 남는다.

## 감수할 점

- 배포 스크립트를 바꾸려면 이 레포 PR과 apply가 필요하다.
- 한 서비스씩 컨테이너를 바꾸므로 배포 중 몇 초 끊길 수 있다.
- GitHub OIDC 공급자는 계정에 하나뿐이라 이미 있는 것을 같이 쓴다. 허용 범위는 역할마다 sub 조건으로 나뉘지만, 공급자가 지워지면 배포가 멈춘다.
