#!/usr/bin/env bash
set -euo pipefail

# Zero-downtime blue-green deployment script for Orbit Beacon.
# Usage:
#   IMAGE_TAG=<commit-sha> PUBLIC_URL=https://example.com ./scripts/deploy-blue-green.sh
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

export IMAGE_PREFIX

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

ensure_nginx_conf() {
  if [ ! -f nginx/default.prod.conf ]; then
    # Fallback HTTP-only config on port 8080 if TLS has not been bootstrapped yet.
    cp nginx/default.conf nginx/default.prod.conf
  fi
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

rollback_to_previous() {
  local prev_color="$1"
  local prev_tag="$2"
  local failed_color="$3"

  echo "Rolling back traffic to ${prev_color} (tag=${prev_tag})..."
  write_upstreams "$prev_color"
  reload_nginx || true

  export WORKER_TAG="$prev_tag"
  docker compose -f "$COMPOSE_FILE" stop worker || true
  docker compose -f "$COMPOSE_FILE" up -d worker
  wait_healthy worker || true

  docker compose -f "$COMPOSE_FILE" stop "api-${failed_color}" "frontend-${failed_color}" || true
}

if [ "${1:-}" = "--rollback" ]; then
  if [ ! -f "$PREV_COLOR_FILE" ] || [ ! -f "$LAST_HEALTHY_FILE" ]; then
    echo "ERROR: No previous healthy deployment recorded for rollback." >&2
    exit 1
  fi
  prev_color="$(cat "$PREV_COLOR_FILE")"
  prev_tag="$(cat "$LAST_HEALTHY_FILE")"
  current_color="$(cat "$ACTIVE_FILE" 2>/dev/null || echo "$prev_color")"
  echo "Rolling back to color=${prev_color}, tag=${prev_tag}..."

  export BLUE_TAG="$prev_tag"
  export GREEN_TAG="$prev_tag"
  export WORKER_TAG="$prev_tag"
  export NGINX_TAG="$prev_tag"

  docker compose -f "$COMPOSE_FILE" up -d "api-${prev_color}" "frontend-${prev_color}"
  wait_healthy "api-${prev_color}"
  wait_healthy "frontend-${prev_color}"

  write_upstreams "$prev_color"
  reload_nginx

  docker compose -f "$COMPOSE_FILE" stop worker || true
  docker compose -f "$COMPOSE_FILE" up -d worker
  wait_healthy worker

  if [ "$current_color" != "$prev_color" ]; then
    docker compose -f "$COMPOSE_FILE" stop "api-${current_color}" "frontend-${current_color}" || true
  fi

  printf '%s' "$prev_color" > "$ACTIVE_FILE"
  printf '%s' "$prev_tag" > "$CURRENT_TAG_FILE"
  echo "Rollback to ${prev_color} (${prev_tag}) complete."
  exit 0
fi

if [ -z "${IMAGE_TAG:-}" ]; then
  echo "ERROR: IMAGE_TAG (commit SHA) is required" >&2
  exit 1
fi

first_deploy=false
if [ ! -f "$ACTIVE_FILE" ] || [ ! -f "$CURRENT_TAG_FILE" ]; then
  first_deploy=true
fi

if [ "$first_deploy" = true ]; then
  current_color=""
  prev_tag=""
  candidate_color="blue"
  export BLUE_TAG="$IMAGE_TAG"
  export GREEN_TAG="$IMAGE_TAG"
  export WORKER_TAG="$IMAGE_TAG"
  export NGINX_TAG="$IMAGE_TAG"
  echo "First-time deployment -> Candidate color: ${candidate_color} (tag=${IMAGE_TAG})"
else
  current_color="$(cat "$ACTIVE_FILE")"
  prev_tag="$(cat "$CURRENT_TAG_FILE")"
  if [ "$current_color" = "blue" ]; then
    candidate_color="green"
    export BLUE_TAG="$prev_tag"
    export GREEN_TAG="$IMAGE_TAG"
  else
    candidate_color="blue"
    export BLUE_TAG="$IMAGE_TAG"
    export GREEN_TAG="$prev_tag"
  fi
  export WORKER_TAG="$IMAGE_TAG"
  export NGINX_TAG="$IMAGE_TAG"
  echo "Active color: ${current_color} (${prev_tag}) -> Candidate color: ${candidate_color} (${IMAGE_TAG})"
fi

echo "Ensuring shared infra (postgres, redis) is healthy..."
docker compose -f "$COMPOSE_FILE" up -d postgres redis
wait_healthy postgres
wait_healthy redis

echo "Pulling commit-SHA images (${IMAGE_TAG})..."
docker compose -f "$COMPOSE_FILE" pull "api-${candidate_color}" "frontend-${candidate_color}" worker nginx

echo "Starting candidate ${candidate_color} upstreams before Nginx..."
docker compose -f "$COMPOSE_FILE" up -d "api-${candidate_color}" "frontend-${candidate_color}"
wait_healthy "api-${candidate_color}"
wait_healthy "frontend-${candidate_color}"

echo "Starting/updating worker (${IMAGE_TAG}) before smoke tests..."
if ! { docker compose -f "$COMPOSE_FILE" stop worker || true; } || \
   ! docker compose -f "$COMPOSE_FILE" up -d worker || \
   ! wait_healthy worker; then
  echo "ERROR: Worker failed to start/become healthy." >&2
  if [ "$first_deploy" = false ]; then
    rollback_to_previous "$current_color" "$prev_tag" "$candidate_color"
  else
    docker compose -f "$COMPOSE_FILE" stop worker "api-${candidate_color}" "frontend-${candidate_color}" || true
  fi
  exit 1
fi

ensure_nginx_conf
write_upstreams "$candidate_color"

if ! docker compose -f "$COMPOSE_FILE" ps -q nginx | grep -q .; then
  echo "Starting Nginx with ${candidate_color} upstreams..."
  docker compose -f "$COMPOSE_FILE" up -d nginx
  wait_healthy nginx
else
  echo "Reloading Nginx to route traffic to ${candidate_color}..."
  if ! reload_nginx; then
    echo "ERROR: Nginx reload failed." >&2
    if [ "$first_deploy" = false ]; then
      rollback_to_previous "$current_color" "$prev_tag" "$candidate_color"
    else
      docker compose -f "$COMPOSE_FILE" stop nginx worker "api-${candidate_color}" "frontend-${candidate_color}" || true
    fi
    exit 1
  fi
fi

echo "Running smoke tests against ${PUBLIC_URL}..."
if ! EXPECTED_COMMIT="$IMAGE_TAG" ./scripts/smoke-test.sh "$PUBLIC_URL"; then
  echo "ERROR: Smoke test failed!" >&2
  if [ "$first_deploy" = false ]; then
    rollback_to_previous "$current_color" "$prev_tag" "$candidate_color"
  else
    echo "First-time deployment failed; stopping failed containers (no previous deployment to roll back to)." >&2
    docker compose -f "$COMPOSE_FILE" stop nginx worker "api-${candidate_color}" "frontend-${candidate_color}" || true
  fi
  exit 1
fi

if [ "$first_deploy" = false ]; then
  printf '%s' "$prev_tag" > "$LAST_HEALTHY_FILE"
  printf '%s' "$current_color" > "$PREV_COLOR_FILE"
fi
printf '%s' "$candidate_color" > "$ACTIVE_FILE"
printf '%s' "$IMAGE_TAG" > "$CURRENT_TAG_FILE"

if [ "$first_deploy" = false ]; then
  echo "Stopping previous ${current_color} containers (images retained for rollback)..."
  docker compose -f "$COMPOSE_FILE" stop "api-${current_color}" "frontend-${current_color}" || true
fi

echo "Deployment succeeded: active=${candidate_color}, tag=${IMAGE_TAG}"
