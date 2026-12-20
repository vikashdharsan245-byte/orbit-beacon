# Orbit Beacon — Live Demo Plan

Sequence I will follow during my Spider R&D DevOps induction demo.

---

## 1. Git & Level 0 Audit (2 min)

```bash
git status
git log --oneline -n 10
git ls-files | grep -E '(^|/)\.env($|\.)'
```
- **What I'll explain:** How I audited the initial commit (`753b60b`), found `services/api/.env.production`, SQL injection, `innerHTML` XSS, path traversal, and missing migration tracking, and why `.env.example` is the only tracked env file now.

---

## 2. Build, Image Sizes & Local Stack (5 min)

```bash
./scripts/build.sh --print-meta
./scripts/build.sh
./scripts/check-image-sizes.sh
docker compose up -d --wait
docker compose ps
docker network inspect orbit-beacon_backend --format '{{.Internal}}'
```
- **What I'll explain:**
  - Why I removed runtime `COMMIT_SHA`/`BUILD_TIME`/`GITHUB_USERNAME` overrides from `docker-compose.yml` so `/version` reflects the built image.
  - Why `backend` is `internal: true` and only `nginx` publishes port `8080`.

---

## 3. Smoke Tests & Nginx Checks (3 min)

```bash
./scripts/smoke-test.sh http://localhost:8080
curl -sI http://localhost:8080/ | grep -iE 'x-frame-options|x-content-type-options|content-security-policy|cache-control|server:'
curl -sI -H "Accept-Encoding: gzip" http://localhost:8080/ | grep -i content-encoding
for i in $(seq 1 30); do curl -s -o /dev/null -w "%{http_code} " http://localhost:8080/api/orders; done; echo
```
- **What I'll explain:** `location ^~ /api/` precedence, content-fingerprinted JS/CSS caching vs `no-store` on `/env.js` and HTML, rate limiting (`429`), and `server_tokens off`.

---

## 4. Failure Drills (3 min)

```bash
./scripts/failure-drills.sh http://localhost:8080
```
- **What I'll explain:** How `/api/health` drops to `503` when Postgres or Redis stops, how the worker pauses its heartbeat instead of faking health, and how queued orders recover when the worker restarts.

---

## 5. Jenkins CI/CD & Blue-Green Deployment (3 min)

- Walk through `Jenkinsfile` stages: Lint/Test (`scripts/lint.sh`) → Gitleaks (`.gitleaks.toml`) → Build + Size Check → Trivy (`HIGH,CRITICAL`) → GHCR Push → SSH Blue-Green Deploy (`scripts/deploy-blue-green.sh`) → Smoke Test & Auto-Rollback.
- Explain how `nginx/prod-upstreams.conf` swaps `blue` ↔ `green` with `nginx -s reload` for zero-downtime cutovers while keeping a single active `worker`.
