# 0002. Terraform state와 실행을 Terraform Cloud에 맡긴다

- 날짜: 2026-12-23
- 상태: 일부 변경 ([0006](0006-terraform-auto-apply.md)에서 Auto Apply를 켬)

## 배경

여러 명이 같은 인프라를 다루려면 state를 공유하고 동시에 적용하지 못하게 막아야 한다. PR에서 plan을 보고, 사람이 승인한 뒤에만 적용하는 흐름도 필요하다.

## 결정

Terraform Cloud(HCP Terraform) 무료 플랜을 쓴다. state 저장, 잠금, plan과 apply 실행을 모두 맡긴다. 자동 적용(Auto Apply)은 끄고 사람이 승인한다.

## 검토한 대안

- **S3 backend**: AWS 안에서 끝나고 외부 서비스가 필요 없다. 하지만 state용 버킷을 Terraform 밖에서 먼저 만들어야 하고, PR plan과 승인 흐름은 GitHub Actions로 직접 만들어야 한다.
- **로컬 state**: 준비할 것이 없지만 팀원끼리 공유하거나 잠글 수 없다.

팀에서 써 보지 않은 도구를 경험해 보려는 목적도 있다.

## 감수할 점

- state에는 비밀값이 들어갈 수 있는데, 이를 외부 서비스에 맡긴다. 계정에 MFA를 켜고 접근 인원을 제한한다.
- 무료 플랜은 관리 리소스 500개, 동시 실행 1개로 제한된다. 지금 규모에는 충분하다.
- Terraform Cloud에 장애가 나면 인프라를 변경할 수 없다. 실행 중인 서비스에는 영향이 없다.
