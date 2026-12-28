# Parameter Store 값 넣기

배포할 때 EC2가 Parameter Store `/vidi/prod/` 값을 읽어 env 파일을 만든다. 필요한 값이 없으면 배포가 시작 전에 멈추고 서버는 그대로다.

## 경로

| 경로 | 넣는 사람 | 내용 |
| --- | --- | --- |
| `/vidi/prod/infra/` | Terraform | DB 호스트, 버킷, 큐 URL (`terraform/parameters.tf`) |
| `/vidi/prod/backend/` | 사람 | backend 비밀값과 앱 설정 |
| `/vidi/prod/cloudflared/` | 사람 | `TUNNEL_TOKEN` |

- backend: vidi-backend `.env.example`의 키 중 `infra`에 없는 것을 전부 넣는다. backend가 키를 추가하면 그 PR을 머지하기 전에 값을 넣는다.
- cloudflared: Cloudflare에서 터널을 만들 때 나오는 토큰. FE·BE 배포 모두에 필요하다.
- `backend`, `cloudflared` 경로의 값은 비밀값이든 아니든 전부 SecureString으로 넣는다.
- 값에 줄바꿈과 작은따옴표(`'`)는 쓸 수 없다.
- 값을 바꾸면 해당 서비스를 다시 배포해야 반영된다.

## 넣는 방법 (PowerShell)

```powershell
# 새로 넣기. 바꿀 때는 --overwrite를 붙인다.
aws ssm put-parameter --region ap-northeast-2 --type SecureString `
  --name /vidi/prod/backend/<KEY> --value '<값>'

# 들어간 키 확인 (값은 출력하지 않음)
aws ssm get-parameters-by-path --region ap-northeast-2 `
  --path /vidi/prod/backend --query 'Parameters[].Name'
```
