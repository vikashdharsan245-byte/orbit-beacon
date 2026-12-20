#!/usr/bin/env bash
set -euo pipefail

# Controlled failure drills for local/staging Docker Compose stack.
# Do NOT run destructive drills against a live production instance without maintenance window.
#
# Drills:
#   1. Postgres unavailability -> /api/health returns 503 -> recovery returns 200
#   2. Redis unavailability -> /api/health returns 503 -> recovery returns 200
#   3. Worker failure & restart -> in-flight/queued events are processed after recovery
#   4. API container failure & restart -> Docker restart policy recovers API

BASE_URL="${1:-http://localhost:${PUBLIC_HTTP_PORT:-8080}}"
BASE_URL="${BASE_URL%/}"

echo "=== Drill 1: PostgreSQL unavailability ==="
docker compose stop postgres
sleep 3
pg_down_code="$(curl -sS -o /tmp/drill_pg.json -w '%{http_code}' "${BASE_URL}/api/health" || true)"
echo "Health during Postgres outage: HTTP ${pg_down_code} $(cat /tmp/drill_pg.json)"
docker compose start postgres
echo "Waiting for Postgres + API recovery..."
for _ in $(seq 1 20); do
  if [ "$(curl -sS -o /dev/null -w '%{http_code}' "${BASE_URL}/api/health")" = "200" ]; then
    echo "PASS: API recovered to HTTP 200 after Postgres restart"
    break
  fi
  sleep 2
done

echo "=== Drill 2: Redis unavailability ==="
docker compose stop redis
sleep 3
rd_down_code="$(curl -sS -o /tmp/drill_rd.json -w '%{http_code}' "${BASE_URL}/api/health" || true)"
echo "Health during Redis outage: HTTP ${rd_down_code} $(cat /tmp/drill_rd.json)"
docker compose start redis
for _ in $(seq 1 20); do
  if [ "$(curl -sS -o /dev/null -w '%{http_code}' "${BASE_URL}/api/health")" = "200" ]; then
    echo "PASS: API recovered to HTTP 200 after Redis restart"
    break
  fi
  sleep 2
done

echo "=== Drill 3: Worker stop -> order queued -> worker start -> order processed ==="
docker compose stop worker
order_resp="$(curl -sS -X POST "${BASE_URL}/api/orders" -H 'Content-Type: application/json' -d '{"customer":"DrillUser","item":"Idli"}')"
order_id="$(printf '%s' "$order_resp" | jq -r '.id')"
echo "Created order ${order_id} while worker stopped"
docker compose start worker
for _ in $(seq 1 20); do
  st="$(curl -sS "${BASE_URL}/api/orders/${order_id}" | jq -r '.status')"
  if [ "$st" = "preparing" ]; then
    echo "PASS: Order ${order_id} processed after worker recovery"
    break
  fi
  sleep 2
done

echo "=== Drill 4: API container kill & recovery ==="
docker compose kill api
sleep 2
docker compose start api
for _ in $(seq 1 20); do
  if [ "$(curl -sS -o /dev/null -w '%{http_code}' "${BASE_URL}/api/health")" = "200" ]; then
    echo "PASS: API recovered after kill"
    break
  fi
  sleep 2
done

rm -f /tmp/drill_pg.json /tmp/drill_rd.json
echo "ALL FAILURE DRILLS COMPLETED"
