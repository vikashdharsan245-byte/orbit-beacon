#!/usr/bin/env bash
set -euo pipefail

# Run all static checks, linters, and unit tests for Orbit Beacon.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

echo "=== 1. JavaScript syntax/lint checks ==="
for svc in api worker frontend; do
  echo "Linting services/${svc}..."
  (cd "services/${svc}" && npm run lint)
done

echo "=== 2. Unit tests ==="
for svc in api worker frontend; do
  echo "Testing services/${svc}..."
  (cd "services/${svc}" && npm test)
done

echo "=== 3. Shell script validation ==="
for sh_file in scripts/*.sh; do
  [ -f "$sh_file" ] || continue
  bash -n "$sh_file"
  echo "Syntax OK: $sh_file"
  if command -v shellcheck >/dev/null 2>&1; then
    shellcheck "$sh_file"
  fi
done

echo "=== 4. Docker Compose config validation ==="
if [ -f .env ]; then
  docker compose config --quiet
else
  # Validate with .env.example temporarily if .env is not present (e.g. fresh CI runner)
  COMPOSE_ENV_FILE=.env.example docker compose --env-file .env.example config --quiet
fi
echo "Docker Compose config: VALID"

echo "=== 5. Nginx config validation ==="
if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  docker run --rm -v "${ROOT_DIR}/nginx/nginx.conf:/etc/nginx/nginx.conf:ro" \
    -v "${ROOT_DIR}/nginx/default.conf:/etc/nginx/conf.d/default.conf:ro" \
    nginx:1.27.3-alpine nginx -t
else
  echo "SKIP: Docker daemon not running; skipping containerized nginx -t"
fi

echo "ALL LINT AND UNIT CHECKS PASSED"
