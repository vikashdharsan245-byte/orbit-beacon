#!/usr/bin/env bash
set -euo pipefail

# Comprehensive local verification script for Orbit Beacon.
# Runs static checks + live stack checks when Docker daemon is available.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

echo "=== Step 1: Lint, unit tests, compose & shell validation ==="
./scripts/lint.sh

echo "=== Step 2: Build metadata check ==="
./scripts/build.sh --print-meta

echo "=== Step 3: Prod Compose syntax ==="
BLUE_TAG=verify-sha GREEN_TAG=verify-sha WORKER_TAG=verify-sha NGINX_TAG=verify-sha \
  docker compose -f docker-compose.prod.yml --env-file .env.example config --quiet
echo "Prod compose config: VALID"

if ! docker info >/dev/null 2>&1; then
  echo "NOTICE: Docker daemon is not running in this environment. Skipping live container build/runtime checks."
  exit 0
fi

echo "=== Step 4: Build & start full stack ==="
./scripts/build.sh
./scripts/check-image-sizes.sh
docker compose up -d --wait

echo "=== Step 5: Smoke tests ==="
./scripts/smoke-test.sh "http://localhost:${PUBLIC_HTTP_PORT:-8080}"

echo "ALL VERIFICATIONS PASSED"
