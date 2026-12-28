# Parameter Store 값 넣기

배포 스크립트(`deploy/deploy.sh`)는 배포할 때마다 Parameter Store `/vidi/prod/` 아래 값을 읽어 서버의 env 파일로 쓴다. 이 중 Terraform이 만들지 않는 값은 사람이 넣는다. 값이 없으면 배포가 시작 전에 멈추고(`failure-unchanged`) 서버는 그대로다.

## 경로

| 경로 | 넣는 사람 | 타입 | 내용 |
| --- | --- | --- | --- |
| `/vidi/prod/infra/` | Terraform (apply 때 자동) | String | DB 호스트, 버킷, 큐 URL. 키 이름은 `terraform/parameters.tf` |
| `/vidi/prod/backend/` | 사람 | SecureString | backend 비밀값과 앱 설정 |
| `/vidi/prod/cloudflared/` | 사람 | SecureString | `TUNNEL_TOKEN` 하나 |

- backend env는 `infra`와 `backend` 경로를 합쳐 만든다. 같은 키가 양쪽에 있으면 배포가 멈추므로 `infra`에 있는 키는 `backend`에 넣지 않는다.
- `infra` 경로는 PR plan 역할도 읽는다. 비밀값은 반드시 `backend`에 넣는다.
- `cloudflared` 값은 frontend, backend 배포 모두에 필요하다. 첫 배포 전에 넣는다.

## 넣어야 하는 키

- **backend**: vidi-backend `.env.example`의 키 중 `terraform/parameters.tf`에 없는 것 전부. 배포 workflow가 배포하는 커밋의 `scripts/prod-env-keys.sh`로 필수 키를 받아 확인한다. backend가 키를 추가하면 그 PR을 머지하기 전에 값을 먼저 넣는다.
- **cloudflared**: `TUNNEL_TOKEN`. Cloudflare 대시보드에서 터널을 만들 때 나오는 토큰이다.

## 값 제약

- 줄바꿈과 작은따옴표(`'`)는 쓸 수 없다. 있으면 배포가 멈춘다.
- `$`는 그대로 들어간다. 이스케이프하지 않는다.

## 넣는 방법

AWS CLI로 넣는다. 콘솔에서 넣어도 되고, 이때 타입은 SecureString, KMS 키는 기본값(`aws/ssm`)을 고른다.

```bash
# 새로 넣기
MSYS_NO_PATHCONV=1 aws ssm put-parameter --region ap-northeast-2 \
  --name /vidi/prod/backend/<KEY> --type SecureString --value '<값>'

# 바꾸기
MSYS_NO_PATHCONV=1 aws ssm put-parameter --region ap-northeast-2 \
  --name /vidi/prod/backend/<KEY> --type SecureString --value '<값>' --overwrite

# 들어간 키 확인 (값은 출력하지 않음)
MSYS_NO_PATHCONV=1 aws ssm get-parameters-by-path --region ap-northeast-2 \
  --path /vidi/prod/backend --query 'Parameters[].Name'
```

- `MSYS_NO_PATHCONV=1`은 Git Bash에서 `/vidi/...`가 Windows 경로로 바뀌는 것을 막는다. 다른 셸에서는 없어도 된다.
- 값이 셸 기록에 남지 않게 하려면 `--value file://값.txt`로 넣고 파일을 지운다.
- 값을 바꿔도 실행 중인 컨테이너에는 반영되지 않는다. 해당 서비스를 다시 배포해야 반영된다.
