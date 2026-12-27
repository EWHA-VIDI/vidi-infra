#!/bin/bash
set -euo pipefail

# 부팅 직후 네트워크가 늦게 잡힐 수 있다.
for attempt in 1 2 3 4 5; do
  dnf install -y docker && break
  [ "$attempt" = 5 ] && exit 1
  sleep 15
done
systemctl enable --now docker
usermod -aG docker ssm-user 2>/dev/null || true

# AL2023 저장소에 compose 플러그인이 없어 직접 받는다. 버전을 올릴 때 체크섬도 바꾼다.
COMPOSE_VERSION="v5.8.1"
COMPOSE_SHA256="e169103deb35aa6633a78eca0a2a0658275d573dd689a33c839c71badfa00cce"
COMPOSE_PATH="/usr/local/lib/docker/cli-plugins/docker-compose"

mkdir -p "$(dirname "$COMPOSE_PATH")"
curl -fsSL "https://github.com/docker/compose/releases/download/${COMPOSE_VERSION}/docker-compose-linux-aarch64" \
  -o "$COMPOSE_PATH"
echo "${COMPOSE_SHA256}  ${COMPOSE_PATH}" | sha256sum -c -
chmod +x "$COMPOSE_PATH"
