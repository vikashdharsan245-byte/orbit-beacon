#!/usr/bin/env bash
set -euo pipefail

# Zero-downtime blue-green deployment script for Orbit Beacon.
# Usage:
#   IMAGE_TAG=<sha> PUBLIC_URL=https://example.com ./scripts/deploy-blue-green.sh
#   ./scripts/deploy-blue-green.sh --rollback

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

COMPOSE_FILE="docker-compose.prod.yml"
STATE_DIR=".deploy-state"
mkdir -p "$STATE_DIR"

ACTIVE_FILE="${STATE_DIR}/active-color"
PREV_COLOR_FILE="${STATE_DIR}/previous-color"
LAST_HEALTHY_FILE="${STATE_DIR}/last-healthy-tag"
CURRENT_TAG_FILE="${STATE_DIR}/current-tag"

IMAGE_PREFIX="${IMAGE_PREFIX:-ghcr.io/vikashdharsan245-byte/orbit-beacon}"
PUBLIC_URL="${PUBLIC_URL:-http://localhost:8080}"

write_upstreams() {
  local color="$1"
  cat > nginx/prod-upstreams.conf <<EOF
upstream frontend_upstream {
    server frontend-${color}:8080;
    keepalive 16;
}

upstream api_upstream {
    server api-${color}:3000;
    keepalive 16;
}
EOF
}

reload_nginx() {
  docker compose -f "$COMPOSE_FILE" exec -T nginx nginx -t
  docker compose -f "$COMPOSE_FILE" exec -T nginx nginx -s reload
}

wait_healthy() {
  local svc="$1"
  local max_wait=60
  local elapsed=0
  while [ "$elapsed" -lt "$max_wait" ]; do
    local status
    status="$(docker compose -f "$COMPOSE_FILE" ps --format json "$svc" 2>/dev/null | jq -r '.Health // empty' 2>/dev/null || true)"
    if [ "$status" = "healthy" ]; then
      echo "Service ${svc} is healthy"
      return 0
    fi
    sleep 2
    elapsed=$((elapsed + 2))
  done
  echo "ERROR: ${svc} did not become healthy within ${max_wait}s" >&2
  return 1
}

if [ "${1:-}" = "--rollback" ]; then
  if [ ! -f "$PREV_COLOR_FILE" ] || [ ! -f "$LAST_HEALTHY_FILE" ]; then
    echo "ERROR: No previous healthy deployment recorded for rollback" >&2
    exit 1
  fi
  prev_color="$(cat "$PREV_COLOR_FILE")"
  prev_tag="$(cat "$LAST_HEALTHY_FILE")"
  echo "Rolling back to color=${prev_color}, tag=${prev_tag}..."

  if [ "$prev_color" = "blue" ]; then
    export BLUE_TAG="$prev_tag"
  else
    export GREEN_TAG="$prev_tag"
  fi
  export WORKER_TAG="$prev_tag"

  docker compose -f "$COMPOSE_FILE" up -d "api-${prev_color}" "frontend-${prev_color}"
  wait_healthy "api-${prev_color}"
  wait_healthy "frontend-${prev_color}"

  write_upstreams "$prev_color"
  reload_nginx

  docker compose -f "$COMPOSE_FILE" stop worker || true
  docker compose -f "$COMPOSE_FILE" up -d worker
  wait_healthy worker

  printf '%s' "$prev_color" > "$ACTIVE_FILE"
  printf '%s' "$prev_tag" > "$CURRENT_TAG_FILE"
  echo "Rollback to ${prev_color} (${prev_tag}) complete."
  exit 0
fi

if [ -z "${IMAGE_TAG:-}" ]; then
  echo "ERROR: IMAGE_TAG is required" >&2
  exit 1
fi

current_color="blue"
if [ -f "$ACTIVE_FILE" ]; then
  current_color="$(cat "$ACTIVE_FILE")"
fi

if [ "$current_color" = "blue" ]; then
  candidate_color="green"
  export GREEN_TAG="$IMAGE_TAG"
else
  candidate_color="blue"
  export BLUE_TAG="$IMAGE_TAG"
fi

echo "Active color: ${current_color} -> Candidate color: ${candidate_color} (tag=${IMAGE_TAG})"

echo "Ensuring shared infra (postgres, redis, nginx) is running..."
docker compose -f "$COMPOSE_FILE" up -d postgres redis
wait_healthy postgres
wait_healthy redis

docker compose -f "$COMPOSE_FILE" pull "api-${candidate_color}" "frontend-${candidate_color}" worker
if ! docker compose -f "$COMPOSE_FILE" ps -q nginx | grep -q .; then
  export NGINX_TAG="$IMAGE_TAG"
  docker compose -f "$COMPOSE_FILE" pull nginx
  docker compose -f "$COMPOSE_FILE" up -d nginx
  wait_healthy nginx
fi

echo "Starting candidate ${candidate_color} containers..."
docker compose -f "$COMPOSE_FILE" up -d "api-${candidate_color}" "frontend-${candidate_color}"
wait_healthy "api-${candidate_color}"
wait_healthy "frontend-${candidate_color}"

echo "Switching Nginx upstream to ${candidate_color}..."
write_upstreams "$candidate_color"
if ! reload_nginx; then
  echo "ERROR: Nginx reload failed; reverting upstreams to ${current_color}..." >&2
  write_upstreams "$current_color"
  reload_nginx || true
  docker compose -f "$COMPOSE_FILE" stop "api-${candidate_color}" "frontend-${candidate_color}" || true
  exit 1
fi

echo "Running smoke tests against ${PUBLIC_URL}..."
if ! EXPECTED_COMMIT="$IMAGE_TAG" ./scripts/smoke-test.sh "$PUBLIC_URL"; then
  echo "ERROR: Smoke test failed! Rolling back traffic to ${current_color}..." >&2
  write_upstreams "$current_color"
  reload_nginx || true
  docker compose -f "$COMPOSE_FILE" stop "api-${candidate_color}" "frontend-${candidate_color}" || true
  exit 1
fi

echo "Updating single active worker to ${IMAGE_TAG}..."
export WORKER_TAG="$IMAGE_TAG"
docker compose -f "$COMPOSE_FILE" stop worker || true
docker compose -f "$COMPOSE_FILE" up -d worker
wait_healthy worker

if [ -f "$CURRENT_TAG_FILE" ]; then
  cp "$CURRENT_TAG_FILE" "$LAST_HEALTHY_FILE"
else
  printf '%s' "$IMAGE_TAG" > "$LAST_HEALTHY_FILE"
fi
printf '%s' "$current_color" > "$PREV_COLOR_FILE"
printf '%s' "$candidate_color" > "$ACTIVE_FILE"
printf '%s' "$IMAGE_TAG" > "$CURRENT_TAG_FILE"

echo "Stopping previous ${current_color} containers (images retained for instant rollback)..."
docker compose -f "$COMPOSE_FILE" stop "api-${current_color}" "frontend-${current_color}" || true

echo "Deployment succeeded: active=${candidate_color}, tag=${IMAGE_TAG}"
