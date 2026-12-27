#!/bin/bash
# 서비스 하나를 새 이미지로 바꾸고, 헬스체크에 실패하면 이전 이미지로 되돌린다.
# SSM 문서 vidi-deploy가 root로 실행한다. 사용법: deploy.sh <frontend|backend> <이미지 태그>
set -euo pipefail

SERVICE="$1"
TAG="$2"
APP_DIR=/opt/vidi
REGION=ap-northeast-2
PARAM_PATH=/vidi/prod

# 서비스별로 Parameter Store에 있어야 하는 키. 하나라도 없으면 배포하지 않는다.
BACKEND_KEYS="DB_URL DB_USERNAME DB_PASSWORD JWT_SECRET CORS_ALLOWED_ORIGINS"
CLOUDFLARED_KEYS="TUNNEL_TOKEN"

cd "$APP_DIR"

# frontend와 backend 배포가 겹치면 앞 배포가 끝날 때까지 최대 10분 기다린다.
exec 9>"$APP_DIR/deploy.lock"
if ! flock -w 600 9; then
  echo "다른 배포가 10분 넘게 끝나지 않았다." >&2
  exit 1
fi

# Parameter Store의 /vidi/prod/<이름>/ 아래 값을 <이름>.env로 쓴다.
render_env() {
  local name="$1" required="$2" out="$APP_DIR/$1.env" tmp
  tmp="$(mktemp)"
  aws ssm get-parameters-by-path --region "$REGION" --path "$PARAM_PATH/$name" \
    --with-decryption --query 'Parameters[].[Name,Value]' --output text |
    while IFS=$'\t' read -r key value; do
      printf '%s=%s\n' "${key##*/}" "$value"
    done >"$tmp"

  local missing=""
  for key in $required; do
    grep -q "^${key}=" "$tmp" || missing="$missing $key"
  done
  if [ -n "$missing" ]; then
    rm -f "$tmp"
    echo "Parameter Store $PARAM_PATH/$name 에 없는 키:$missing" >&2
    exit 1
  fi

  install -m 600 "$tmp" "$out"
  rm -f "$tmp"
}

render_env backend "$BACKEND_KEYS"
render_env cloudflared "$CLOUDFLARED_KEYS"

ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
REGISTRY="$ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com"
aws ecr get-login-password --region "$REGION" |
  docker login --username AWS --password-stdin "$REGISTRY" >/dev/null

# 지금 떠 있는 태그를 tags.env에 보관한다. 롤백할 때 이 값으로 되돌린다.
TAGS_FILE="$APP_DIR/tags.env"
touch "$TAGS_FILE"
TAG_KEY="$(echo "$SERVICE" | tr '[:lower:]' '[:upper:]')_TAG"
PREVIOUS_TAG="$(sed -n "s/^${TAG_KEY}=//p" "$TAGS_FILE")"

set_tag() {
  {
    grep -v -e "^REGISTRY=" -e "^${TAG_KEY}=" "$TAGS_FILE" || true
    echo "REGISTRY=$REGISTRY"
    echo "${TAG_KEY}=$1"
  } >"$TAGS_FILE.new"
  mv "$TAGS_FILE.new" "$TAGS_FILE"
}

compose() {
  docker compose --env-file "$TAGS_FILE" -f "$APP_DIR/compose.yml" "$@"
}

healthy() {
  case "$SERVICE" in
    backend) curl -fsS http://127.0.0.1:8080/actuator/health | grep -q '"status":"UP"' ;;
    frontend) curl -fsS http://127.0.0.1:8081/healthz >/dev/null ;;
  esac
}

wait_healthy() {
  for _ in $(seq 1 30); do
    if healthy; then
      return 0
    fi
    sleep 5
  done
  return 1
}

echo "$SERVICE: ${PREVIOUS_TAG:-없음} -> $TAG"
set_tag "$TAG"
compose pull "$SERVICE"
compose up -d --no-deps "$SERVICE"

if wait_healthy; then
  compose up -d --no-deps cloudflared
  docker image prune -f >/dev/null
  echo "$SERVICE 배포 완료: $TAG"
  exit 0
fi

echo "$SERVICE 헬스체크 실패." >&2
compose logs --tail 50 "$SERVICE" >&2 || true
if [ -n "$PREVIOUS_TAG" ]; then
  echo "이전 태그로 되돌린다: $PREVIOUS_TAG" >&2
  set_tag "$PREVIOUS_TAG"
  compose up -d --no-deps "$SERVICE"
fi
exit 1
