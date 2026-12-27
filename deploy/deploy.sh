#!/bin/bash
# 서비스 하나를 새 이미지로 바꾸고, 헬스체크에 실패하면 이전 이미지와 이전 설정으로 되돌린다.
# SSM 문서 vidi-deploy-<서비스>가 배포 잠금을 잡은 뒤 root로 실행한다.
# 사용법: deploy.sh <frontend|backend> <이미지 태그>
#
# 끝날 때 결과를 한 줄 출력하고, workflow가 이 줄로 결과를 판단한다.
#   DEPLOY_RESULT=success              새 버전으로 바뀜
#   DEPLOY_RESULT=failure-unchanged    바꾸기 전에 멈춤. 떠 있던 버전 그대로
#   DEPLOY_RESULT=failure-rolled-back  새 버전이 실패해 이전 버전으로 되돌렸고, 이전 버전이 정상
#   DEPLOY_RESULT=failure-down         되돌리지 못했거나 이전 버전이 없음. 서비스가 내려가 있을 수 있음
#   DEPLOY_RESULT=failure-tunnel       새 버전은 정상이지만 cloudflared를 띄우지 못함
#
# 시간 상한(SSM 문서 timeoutSeconds 1500초 안에서): 잠금 대기 300초, 헬스체크 최대 약 240초씩 두 번.
set -euo pipefail

SERVICE="$1"
TAG="$2"
APP_DIR=/opt/vidi
REGION=ap-northeast-2
PARAM_PATH=/vidi/prod
HEALTH_TRIES=24
TAGS_FILE="$APP_DIR/tags.env"
CANDIDATE_FILE="$APP_DIR/tags.env.candidate"

# 서비스별로 Parameter Store에 있어야 하는 키. 하나라도 없으면 배포하지 않는다.
BACKEND_KEYS="DB_URL DB_USERNAME DB_PASSWORD JWT_SECRET CORS_ALLOWED_ORIGINS"
CLOUDFLARED_KEYS="TUNNEL_TOKEN"

RESULT=failure-unchanged
trap 'echo "DEPLOY_RESULT=$RESULT"' EXIT

cd "$APP_DIR"
rm -f "$APP_DIR"/*.env.new "$CANDIDATE_FILE" 2>/dev/null || true

# Parameter Store의 /vidi/prod/<이름>/ 아래 값을 <이름>.env.new로 쓴다.
# compose는 따옴표 없는 값의 $를 변수로 해석하므로 작은따옴표로 감싼다.
# 줄바꿈이나 작은따옴표가 든 값은 env 파일에 그대로 쓸 수 없어 배포를 멈춘다.
render_env() {
  local name="$1" required="$2"
  aws ssm get-parameters-by-path --region "$REGION" --path "$PARAM_PATH/$name" \
    --with-decryption --output json |
    python3 -c '
import json, sys
required = sys.argv[1].split()
params = {p["Name"].rsplit("/", 1)[1]: p["Value"] for p in json.load(sys.stdin)["Parameters"]}
missing = [k for k in required if k not in params]
if missing:
    sys.exit("Parameter Store %s 에 없는 키: %s" % (sys.argv[2], " ".join(missing)))
for key, value in sorted(params.items()):
    if "\n" in value or "\r" in value or "'\''" in value:
        sys.exit("%s 값에 줄바꿈이나 작은따옴표가 있어 env 파일에 쓸 수 없다." % key)
    print("%s='\''%s'\''" % (key, value))
' "$required" "$PARAM_PATH/$name" >"$APP_DIR/$name.env.new"
  chmod 600 "$APP_DIR/$name.env.new"
}

ENV_NAMES="backend cloudflared"
render_env backend "$BACKEND_KEYS"
render_env cloudflared "$CLOUDFLARED_KEYS"

ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
REGISTRY="$ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com"
aws ecr get-login-password --region "$REGION" |
  docker login --username AWS --password-stdin "$REGISTRY" >/dev/null

# tags.env에는 지금 정상으로 떠 있는 태그만 둔다. 새 태그는 헬스체크를 통과한 뒤에 확정한다.
touch "$TAGS_FILE"
TAG_KEY="$(echo "$SERVICE" | tr '[:lower:]' '[:upper:]')_TAG"
PREVIOUS_TAG="$(sed -n "s/^${TAG_KEY}=//p" "$TAGS_FILE")"

{
  grep -v -e "^REGISTRY=" -e "^${TAG_KEY}=" "$TAGS_FILE" || true
  echo "REGISTRY=$REGISTRY"
  echo "${TAG_KEY}=$TAG"
} >"$CANDIDATE_FILE"

compose() {
  local env_file="$1"
  shift
  docker compose --env-file "$env_file" -f "$APP_DIR/compose.yml" "$@"
}

healthy() {
  case "$SERVICE" in
    # pipefail 아래에서 grep -q로 받으면 curl이 SIGPIPE로 실패할 수 있어 변수로 받는다.
    backend) [[ "$(curl -fsS --max-time 5 http://127.0.0.1:8080/actuator/health)" == *'"status":"UP"'* ]] ;;
    frontend) curl -fsS --max-time 5 http://127.0.0.1:8081/healthz >/dev/null ;;
  esac
}

wait_healthy() {
  for _ in $(seq 1 "$HEALTH_TRIES"); do
    if healthy; then
      return 0
    fi
    sleep 5
  done
  return 1
}

# 새 설정을 적용하기 전 상태로 env 파일을 백업하고, 실패하면 되돌린다.
backup_env() {
  for name in $ENV_NAMES; do
    if [ -f "$APP_DIR/$name.env" ]; then
      cp -p "$APP_DIR/$name.env" "$APP_DIR/$name.env.prev"
    else
      rm -f "$APP_DIR/$name.env.prev"
    fi
    mv "$APP_DIR/$name.env.new" "$APP_DIR/$name.env"
  done
}

restore_env() {
  for name in $ENV_NAMES; do
    if [ -f "$APP_DIR/$name.env.prev" ]; then
      mv "$APP_DIR/$name.env.prev" "$APP_DIR/$name.env"
    fi
  done
}

rollback() {
  rm -f "$CANDIDATE_FILE"
  restore_env
  if [ -z "$PREVIOUS_TAG" ]; then
    echo "이전 버전이 없어 $SERVICE 컨테이너를 내린다." >&2
    compose "$TAGS_FILE" rm -sf "$SERVICE" || true
    RESULT=failure-down
    exit 1
  fi

  echo "이전 버전으로 되돌린다: $PREVIOUS_TAG" >&2
  if compose "$TAGS_FILE" up -d --no-deps --force-recreate "$SERVICE" && wait_healthy; then
    echo "이전 버전이 정상으로 돌아왔다." >&2
    RESULT=failure-rolled-back
  else
    echo "이전 버전도 정상으로 돌아오지 않았다. 서버에서 확인이 필요하다." >&2
    RESULT=failure-down
  fi
  exit 1
}

echo "$SERVICE: ${PREVIOUS_TAG:-없음} -> $TAG"
if ! compose "$CANDIDATE_FILE" pull --quiet "$SERVICE"; then
  echo "$SERVICE 이미지를 받지 못했다." >&2
  rm -f "$CANDIDATE_FILE" "$APP_DIR"/*.env.new
  exit 1
fi

backup_env
if ! compose "$CANDIDATE_FILE" up -d --no-deps --force-recreate "$SERVICE"; then
  echo "$SERVICE 컨테이너를 띄우지 못했다." >&2
  rollback
fi

if ! wait_healthy; then
  # 컨테이너 로그는 공개 workflow 로그로 나가지 않게 출력하지 않는다. 서버에서 docker compose logs로 본다.
  echo "$SERVICE 헬스체크 실패." >&2
  rollback
fi

mv "$CANDIDATE_FILE" "$TAGS_FILE"
rm -f "$APP_DIR"/*.env.prev
echo "$SERVICE 배포 완료: $TAG"

if ! compose "$TAGS_FILE" up -d --no-deps cloudflared; then
  echo "cloudflared를 띄우지 못했다. 외부에서 접속되지 않을 수 있다." >&2
  RESULT=failure-tunnel
  exit 1
fi

docker image prune -f >/dev/null || true
RESULT=success
