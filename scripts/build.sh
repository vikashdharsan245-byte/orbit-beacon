#!/usr/bin/env bash
set -euo pipefail

# Build Orbit Beacon images with required API build metadata.
# Usage:
#   ./scripts/build.sh                # build using docker compose
#   ./scripts/build.sh --print-meta   # print resolved metadata only

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

if [ -f .env ]; then
  # shellcheck disable=SC1091
  set -a
  . ./.env
  set +a
fi

print_meta_only=false
if [ "${1:-}" = "--print-meta" ]; then
  print_meta_only=true
fi

if ! command -v git >/dev/null 2>&1; then
  echo "ERROR: git is required to determine COMMIT_SHA" >&2
  exit 1
fi

COMMIT_SHA="$(git rev-parse HEAD)"
BUILD_TIME="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"

# Prefer explicit env var; otherwise use authenticated GitHub CLI account or default.
GITHUB_USERNAME="${GITHUB_USERNAME:-}"
if [ -z "$GITHUB_USERNAME" ] || [ "$GITHUB_USERNAME" = "your-github-username" ]; then
  if command -v gh >/dev/null 2>&1; then
    GITHUB_USERNAME="$(gh api user -q .login 2>/dev/null || true)"
  else
    GITHUB_USERNAME=""
  fi
fi
if [ -z "$GITHUB_USERNAME" ]; then
  GITHUB_USERNAME="vikashdharsan245-byte"
fi

if [ -z "$GITHUB_USERNAME" ]; then
  echo "ERROR: Could not determine GitHub username." >&2
  echo "Set GITHUB_USERNAME explicitly or authenticate with: gh auth login" >&2
  echo "Refusing to guess GitHub username from git remote owner or git config user.name." >&2
  exit 1
fi

# Validate metadata
if [ -z "$COMMIT_SHA" ] || [ -z "$BUILD_TIME" ] || [ -z "$GITHUB_USERNAME" ]; then
  echo "ERROR: COMMIT_SHA, BUILD_TIME, and GITHUB_USERNAME must all be set." >&2
  exit 1
fi

dirty_state="clean"
if [ -n "$(git status --porcelain 2>/dev/null)" ]; then
  dirty_state="dirty"
fi

export COMMIT_SHA BUILD_TIME GITHUB_USERNAME

echo "Build metadata:"
echo "  COMMIT_SHA=$COMMIT_SHA"
echo "  BUILD_TIME=$BUILD_TIME"
echo "  GITHUB_USERNAME=$GITHUB_USERNAME"
echo "  GIT_WORKTREE=$dirty_state"
if [ "$dirty_state" = "dirty" ]; then
  echo "NOTE: Working tree has uncommitted changes. The commit SHA does not represent dirty local modifications." >&2
fi

if [ "$print_meta_only" = true ]; then
  exit 0
fi

if ! command -v docker >/dev/null 2>&1; then
  echo "ERROR: docker is required to build images" >&2
  exit 1
fi

docker compose build --build-arg COMMIT_SHA="$COMMIT_SHA" --build-arg BUILD_TIME="$BUILD_TIME" --build-arg GITHUB_USERNAME="$GITHUB_USERNAME" api
docker compose build frontend worker nginx
