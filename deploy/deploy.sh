#!/bin/bash
# 사용법: deploy.sh <frontend|backend> <이미지 태그> [필수 키 목록]
# 끝날 때 출력하는 결과 줄을 workflow가 읽는다.
#   DEPLOY_RESULT=success              새 버전으로 바뀜
#   DEPLOY_RESULT=failure-unchanged    바꾸기 전에 멈춤. 떠 있던 버전 그대로
#   DEPLOY_RESULT=failure-rolled-back  새 버전이 실패해 이전 버전으로 되돌렸고, 이전 버전이 정상
#   DEPLOY_RESULT=failure-down         되돌리지 못했거나 이전 버전이 없음. 서비스가 내려가 있을 수 있음
#   DEPLOY_RESULT=failure-tunnel       새 버전은 정상이지만 cloudflared를 띄우지 못함
set -euo pipefail

SERVICE="$1"
TAG="$2"
APP_DIR=/opt/vidi
REGION=ap-northeast-2
PARAM_PATH=/vidi/prod
HEALTH_TRIES=24
TAGS_FILE="$APP_DIR/tags.env"
CANDIDATE_FILE="$APP_DIR/tags.env.candidate"

# 없으면 배포를 멈추는 키. 배포 workflow가 그 커밋의 vidi-backend .env.example에서 읽어 넘긴다.
BACKEND_KEYS="${3:-}"
CLOUDFLARED_KEYS="TUNNEL_TOKEN"

RESULT=failure-unchanged
trap 'echo "DEPLOY_RESULT=$RESULT"' EXIT

cd "$APP_DIR"
rm -f "$APP_DIR"/*.env.new "$CANDIDATE_FILE" 2>/dev/null || true

# compose가 따옴표 없는 값의 $를 변수로 해석해서 작은따옴표로 감싼다.
# 경로를 여러 개 받으면 합친다. 같은 키가 두 경로에 있으면 어느 값이 맞는지 알 수 없어 멈춘다.
render_env() {
  local name="$1" required="$2" path
  shift 2
  for path in "$@"; do
    aws ssm get-parameters-by-path --region "$REGION" --path "$path" \
      --with-decryption --output json || exit 1
  done |
    python3 -c '
import json, sys
required = sys.argv[1].split()
text, decoder, pos = sys.stdin.read(), json.JSONDecoder(), 0
params, source = {}, {}
while text[pos:].strip():
    pos = len(text) - len(text[pos:].lstrip())
    page, pos = decoder.raw_decode(text, pos)
    for p in page["Parameters"]:
        path, key = p["Name"].rsplit("/", 1)
        if key in params:
            sys.exit("키 %s 가 %s, %s 에 모두 있다. 한 곳에서 지운다." % (key, source[key], path))
        params[key], source[key] = p["Value"], path
missing = [k for k in required if k not in params]
if missing:
    sys.exit("Parameter Store %s 에 없는 키: %s" % (sys.argv[2], " ".join(missing)))
for key, value in sorted(params.items()):
    if "\n" in value or "\r" in value or "'\''" in value:
        sys.exit("%s 값에 줄바꿈이나 작은따옴표가 있어 env 파일에 쓸 수 없다." % key)
    print("%s='\''%s'\''" % (key, value))
' "$required" "$*" >"$APP_DIR/$name.env.new"
  chmod 600 "$APP_DIR/$name.env.new"
}

# 배포하는 서비스의 env만 바꿔서 다른 서비스의 롤백 기준을 유지한다.
if [ "$SERVICE" = backend ]; then
  read -ra backend_key_list <<<"$BACKEND_KEYS"
  if [ "${#backend_key_list[@]}" -eq 0 ]; then
    echo "필수 키 목록이 비어 있다. vidi-backend .env.example을 확인한다." >&2
    exit 1
  fi
  ENV_NAMES="backend cloudflared"
  # infra는 Terraform이 넣는 값(DB 호스트, 버킷, 큐), backend는 사람이 넣는 값(비밀값, 앱 설정)이다.
  render_env backend "$BACKEND_KEYS" "$PARAM_PATH/backend" "$PARAM_PATH/infra"
else
  ENV_NAMES="cloudflared"
  # compose가 다른 서비스의 env_file도 확인한다.
  [ -f "$APP_DIR/backend.env" ] || install -m 600 /dev/null "$APP_DIR/backend.env"
fi
render_env cloudflared "$CLOUDFLARED_KEYS" "$PARAM_PATH/cloudflared"

ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
REGISTRY="$ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com"
aws ecr get-login-password --region "$REGION" |
  docker login --username AWS --password-stdin "$REGISTRY" >/dev/null

# tags.env에는 정상으로 떠 있는 태그만 둔다.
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
    # grep -q는 pipefail에서 curl SIGPIPE로 실패할 수 있다.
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
  # 컨테이너 로그는 공개 workflow 로그에 남기지 않는다.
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

docker image prune -af >/dev/null || true
RESULT=success
