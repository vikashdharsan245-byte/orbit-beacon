#!/usr/bin/env bash
set -euo pipefail

# Checks Docker image sizes against configured limits.
# Exits non-zero if any image exceeds limit or cannot be verified.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

if [ -f .env ]; then
  # shellcheck disable=SC1091
  set -a
  . ./.env
  set +a
fi

if ! command -v docker >/dev/null 2>&1; then
  echo "ERROR: docker is required" >&2
  exit 1
fi

# Service image refs (from compose defaults)
API_IMAGE="${API_IMAGE:-orbit-beacon-api:local}"
WORKER_IMAGE="${WORKER_IMAGE:-orbit-beacon-worker:local}"
FRONTEND_IMAGE="${FRONTEND_IMAGE:-orbit-beacon-frontend:local}"
NGINX_IMAGE="${NGINX_IMAGE:-orbit-beacon-nginx:local}"
POSTGRES_IMAGE="${POSTGRES_IMAGE:-postgres:16.4-alpine}"
REDIS_IMAGE="${REDIS_IMAGE:-redis:7.2.5-alpine}"

# Limits in MB
MAX_API_IMAGE_MB="${MAX_API_IMAGE_MB:-250}"
MAX_WORKER_IMAGE_MB="${MAX_WORKER_IMAGE_MB:-250}"
MAX_FRONTEND_IMAGE_MB="${MAX_FRONTEND_IMAGE_MB:-250}"
MAX_NGINX_IMAGE_MB="${MAX_NGINX_IMAGE_MB:-60}"
MAX_POSTGRES_IMAGE_MB="${MAX_POSTGRES_IMAGE_MB:-350}"
MAX_REDIS_IMAGE_MB="${MAX_REDIS_IMAGE_MB:-80}"

fail=0

bytes_to_mb() {
  # integer MB (decimal, 1 MB = 1000000 bytes) for consistent reporting
  local bytes="$1"
  awk "BEGIN {printf \"%.2f\", ${bytes}/1000000}"
}

check_one() {
  local name="$1"
  local image="$2"
  local limit_mb="$3"

  if ! docker image inspect "$image" >/dev/null 2>&1; then
    echo "FAIL  $name  image='$image'  reason=not-found"
    fail=1
    return
  fi

  local bytes
  bytes="$(docker image inspect "$image" --format '{{.Size}}' 2>/dev/null || true)"
  if [ -z "$bytes" ] || ! [[ "$bytes" =~ ^[0-9]+$ ]]; then
    echo "FAIL  $name  image='$image'  reason=size-unavailable"
    fail=1
    return
  fi

  local size_mb
  size_mb="$(bytes_to_mb "$bytes")"
  local over
  over="$(awk "BEGIN {print (${size_mb} > ${limit_mb}) ? 1 : 0}")"
  if [ "$over" = "1" ]; then
    echo "FAIL  $name  image='$image'  size=${size_mb}MB  limit=${limit_mb}MB"
    fail=1
  else
    echo "PASS  $name  image='$image'  size=${size_mb}MB  limit=${limit_mb}MB"
  fi
}

echo "Image size check (1 MB = 1,000,000 bytes)"
echo "----------------------------------------"
check_one "api" "$API_IMAGE" "$MAX_API_IMAGE_MB"
check_one "worker" "$WORKER_IMAGE" "$MAX_WORKER_IMAGE_MB"
check_one "frontend" "$FRONTEND_IMAGE" "$MAX_FRONTEND_IMAGE_MB"
check_one "nginx" "$NGINX_IMAGE" "$MAX_NGINX_IMAGE_MB"
check_one "postgres" "$POSTGRES_IMAGE" "$MAX_POSTGRES_IMAGE_MB"
check_one "redis" "$REDIS_IMAGE" "$MAX_REDIS_IMAGE_MB"

if [ "$fail" -ne 0 ]; then
  echo "RESULT: FAIL"
  exit 1
fi

echo "RESULT: PASS"
