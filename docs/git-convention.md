# Git 컨벤션

팀 공통 규칙은 [vidi-backend의 Git 컨벤션](https://github.com/EWHA-VIDI/vidi-backend/blob/develop/docs/git-convention.md)을 따른다. 여기에는 자주 쓰는 형식과 이 레포에서 다른 점만 적는다.

## 형식

| 항목 | 형식 | 예시 |
| --- | --- | --- |
| 브랜치 | `type/VIDI-번호-설명` | `infra/VIDI-55-aws-deployment` |
| 커밋, PR 제목 | `type(scope): 작업 내용 [VIDI-번호]` | `infra(network): VPC와 서브넷 구성 [VIDI-55]` |

- type: feat, fix, style, refactor, docs, test, chore, build, ci, perf, revert, infra, release
- AWS 리소스와 배포 설정 변경은 `infra`를 쓴다.
- scope는 선택이다. 예: network, compute, database, storage, queue, iam, deploy, monitoring

## 이 레포에서 다른 점

- develop 없이 main만 사용한다. 작업 브랜치는 main에서 만들고 main으로 PR을 보낸다.
- Squash and Merge만 사용한다. PR 제목이 main의 커밋 메시지가 된다.
- 필수 승인 수는 0명이다. 리소스 삭제·교체, 권한, 비용이 바뀌는 PR은 팀원 리뷰를 받는다.
