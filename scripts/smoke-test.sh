#!/usr/bin/env bash
set -euo pipefail

# End-to-end smoke test for Orbit Beacon.
# Usage:
#   ./scripts/smoke-test.sh [BASE_URL]
# Optional env vars:
#   EXPECTED_COMMIT=<sha>
#   EXPECTED_USER=<github_username>

BASE_URL="${1:-http://localhost:${PUBLIC_HTTP_PORT:-8080}}"
BASE_URL="${BASE_URL%/}"

echo "Running smoke tests against ${BASE_URL}..."

echo "1. Checking frontend / ..."
front_status="$(curl -sS -o /tmp/smoke_front.html -w '%{http_code}' "${BASE_URL}/")"
if [ "$front_status" != "200" ]; then
  echo "FAIL: GET / returned HTTP ${front_status}" >&2
  exit 1
fi
if ! grep -q "Beacon" /tmp/smoke_front.html; then
  echo "FAIL: GET / response did not contain 'Beacon'" >&2
  exit 1
fi
echo "PASS: GET / (200)"

echo "2. Checking /api/health ..."
health_resp="$(curl -sS -w '\n%{http_code}' "${BASE_URL}/api/health")"
health_code="$(printf '%s\n' "$health_resp" | tail -n1)"
health_body="$(printf '%s\n' "$health_resp" | sed '$d')"
if [ "$health_code" != "200" ]; then
  echo "FAIL: GET /api/health returned HTTP ${health_code}: ${health_body}" >&2
  exit 1
fi
if ! printf '%s' "$health_body" | jq -e '.status == "healthy" and .postgres == "healthy" and .redis == "healthy"' >/dev/null 2>&1; then
  echo "FAIL: /api/health payload unhealthy: ${health_body}" >&2
  exit 1
fi
echo "PASS: GET /api/health (${health_body})"

echo "3. Checking /api/version ..."
ver_resp="$(curl -sS -w '\n%{http_code}' "${BASE_URL}/api/version")"
ver_code="$(printf '%s\n' "$ver_resp" | tail -n1)"
ver_body="$(printf '%s\n' "$ver_resp" | sed '$d')"
if [ "$ver_code" != "200" ]; then
  echo "FAIL: GET /api/version returned HTTP ${ver_code}" >&2
  exit 1
fi
actual_sha="$(printf '%s' "$ver_body" | jq -r '.commit_sha // empty')"
actual_user="$(printf '%s' "$ver_body" | jq -r '.github_username // empty')"
actual_time="$(printf '%s' "$ver_body" | jq -r '.build_time // empty')"
if [ -z "$actual_sha" ] || [ "$actual_sha" = "unknown" ] || [ -z "$actual_time" ] || [ "$actual_time" = "unknown" ]; then
  echo "FAIL: /api/version has missing/unknown metadata: ${ver_body}" >&2
  exit 1
fi
if [ -n "${EXPECTED_COMMIT:-}" ] && [ "$actual_sha" != "$EXPECTED_COMMIT" ]; then
  echo "FAIL: expected commit_sha=${EXPECTED_COMMIT}, got ${actual_sha}" >&2
  exit 1
fi
if [ -n "${EXPECTED_USER:-}" ] && [ "$actual_user" != "$EXPECTED_USER" ]; then
  echo "FAIL: expected github_username=${EXPECTED_USER}, got ${actual_user}" >&2
  exit 1
fi
echo "PASS: GET /api/version (${ver_body})"

echo "4. Checking end-to-end order workflow (API -> Postgres -> Redis -> Worker) ..."
create_resp="$(curl -sS -w '\n%{http_code}' -X POST "${BASE_URL}/api/orders" \
  -H 'Content-Type: application/json' \
  -d '{"customer":"SmokeTest","item":"Filter Coffee"}')"
create_code="$(printf '%s\n' "$create_resp" | tail -n1)"
create_body="$(printf '%s\n' "$create_resp" | sed '$d')"
if [ "$create_code" != "201" ]; then
  echo "FAIL: POST /api/orders returned HTTP ${create_code}: ${create_body}" >&2
  exit 1
fi
order_id="$(printf '%s' "$create_body" | jq -r '.id')"
if [ -z "$order_id" ] || [ "$order_id" = "null" ]; then
  echo "FAIL: POST /api/orders did not return order id: ${create_body}" >&2
  exit 1
fi

processed=false
for _ in $(seq 1 20); do
  order_body="$(curl -sS "${BASE_URL}/api/orders/${order_id}")"
  order_status="$(printf '%s' "$order_body" | jq -r '.status // empty')"
  if [ "$order_status" = "preparing" ]; then
    processed=true
    break
  fi
  sleep 1
done
if [ "$processed" != "true" ]; then
  echo "FAIL: Order ${order_id} was not processed by worker within 20s" >&2
  exit 1
fi
echo "PASS: Order ${order_id} processed to 'preparing'"

echo "5. Checking SQLi input validation ..."
sqli_code="$(curl -sS -o /dev/null -w '%{http_code}' --get --data-urlencode "status=placed' OR '1'='1" "${BASE_URL}/api/orders")"
if [ "$sqli_code" != "400" ]; then
  echo "FAIL: expected 400 on invalid status filter, got ${sqli_code}" >&2
  exit 1
fi
echo "PASS: Invalid status rejected with 400"

rm -f /tmp/smoke_front.html
echo "ALL SMOKE TESTS PASSED"
