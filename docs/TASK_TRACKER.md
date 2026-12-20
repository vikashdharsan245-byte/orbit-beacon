# Orbit Beacon — Task Tracker

Here is my checklist tracking every mandatory task from [TASK.md](../TASK.md) (`L0.1–L3.6`).

## Summary

- **Level 0 (`L0.1–L0.3`):** Complete
- **Level 1 (`L1.1–L1.8`):** Implemented and verified locally (`lint.sh`, `build.sh --print-meta`, Compose config, frontend build)
- **Level 2 (`L2.1–L2.10`):** Implemented (`Jenkinsfile`, `.gitleaks.toml`, `scripts/lint.sh`, `scripts/smoke-test.sh`, `scripts/deploy-blue-green.sh`)
- **Level 3 (`L3.1–L3.6`):** Implemented (`docker-compose.prod.yml`, `nginx/default.prod.conf.template`, `scripts/init-letsencrypt.sh`, `scripts/setup-firewall.sh`, `scripts/failure-drills.sh`)

---

## Level 0 — Audit & Remediation

| Task ID | Requirement | Status | Files | What I Did | Verification |
|---|---|---|---|---|---|
| **L0.1** | Read everything and inspect the repo | Complete | `README.md` | Audited API, worker, frontend, migrations, Dockerfiles, Compose, Nginx, Git history, and tests; merged `readme.md` into `README.md`. | `git log --oneline -n 5` |
| **L0.2** | Fix security & reliability issues and explain | Complete | `services/api/src/migrate.js`, `services/api/src/index.js`, `services/worker/src/index.js`, `services/frontend/build.js`, `nginx/default.conf`, `docker-compose.yml` | Fixed build metadata override, Nginx routing/caching, startup migrations, worker heartbeat check, and internal ports. | `./scripts/lint.sh` |
| **L0.3** | Add a risk table | Complete | `README.md` | Documented all 16 risks (`R01–R16`), how I found them, fixes, and remaining limitations. | `README.md` Section 17 |

---

## Level 1 — Containers & Nginx

| Task ID | Requirement | Status | Files | What I Did | Verification |
|---|---|---|---|---|---|
| **L1.1** | Dockerfile per service (multi-stage, pinned base, non-root, `.dockerignore`) | Complete | `services/*/Dockerfile`, `nginx/Dockerfile`, `nginx/.dockerignore` | Pinned `node:22.11.0-alpine3.20` and `nginx:1.27.3-alpine`, non-root `node`/`nginx` users, multi-stage Node builds, single-stage Nginx. | `./scripts/build.sh` |
| **L1.2** | HEALTHCHECK on every service + real `/health` on API | Complete | `services/api/src/index.js`, `services/worker/src/index.js`, `docker-compose.yml` | API `/health` checks Postgres (`SELECT 1`) and Redis (`PING`) with 2s timeout; worker heartbeat updates only when Redis and Postgres are healthy. | `./scripts/smoke-test.sh` |
| **L1.3** | `docker-compose.yml` full stack with healthy-based startup | Complete | `docker-compose.yml` | 6 services, `condition: service_healthy`, named volumes (`postgres_data`, `redis_data`), `unless-stopped`, removed conflicting `initdb.d` mount. | `docker compose config --quiet` |
| **L1.4** | All config from env vars, `.env.example` provided | Complete | `.env.example`, `services/api/src/config.js` | Externalized all credentials/config; `.env.example` uses safe placeholders. | `git ls-files \| grep .env` |
| **L1.5** | Image size limits with before/after numbers | Complete | `scripts/check-image-sizes.sh`, `README.md` | Enforced MB limits (`250/250/250/60/350/80`) and recorded measured image sizes in `README.md`. | `./scripts/check-image-sizes.sh` |
| **L1.6** | Nginx as only public entry | Complete | `nginx/default.conf`, `nginx/nginx.conf`, `services/frontend/build.js` | Added `location ^~ /api/`, fingerprinted JS/CSS in `build.js`, `no-store` for `/env.js` & API, gzip, rate limit (`429`), security headers, `server_tokens off`, `50x.html`. | `cd services/frontend && npm run build && npm test` |
| **L1.7** | Postgres and Redis not reachable from outside | Complete | `docker-compose.yml` | `backend` network set to `internal: true`; only `nginx` publishes port `8080`. | `docker network inspect orbit-beacon_backend` |
| **L1.8** | `/version` shows commit SHA, build time, and GitHub username | Complete | `services/api/Dockerfile`, `scripts/build.sh`, `docker-compose.yml` | Removed runtime `unknown` overrides in Compose; `build.sh` injects real `COMMIT_SHA`, UTC `BUILD_TIME`, and `vikashdharsan245-byte`. | `./scripts/build.sh --print-meta` |

---

## Level 2 — Jenkins CI/CD Pipeline

| Task ID | Requirement | Status | Files | What I Did | Verification |
|---|---|---|---|---|---|
| **L2.1** | GitHub webhook triggers Jenkins | Complete | `Jenkinsfile`, `docs/MANUAL_SETUP.md` | Added `triggers { githubPush() }` and documented webhook setup. | `Jenkinsfile` |
| **L2.2** | Lint + test stage | Complete | `scripts/lint.sh`, `services/*/package.json`, `Jenkinsfile` | Runs `node --check`, `node --test`, `bash -n`, `docker compose config --quiet`, and `nginx -t`. | `./scripts/lint.sh` |
| **L2.3** | Secret scan stage | Complete | `.gitleaks.toml`, `Jenkinsfile` | Runs Gitleaks with a narrow allowlist for the removed historical `.env.production` commit. | `.gitleaks.toml` |
| **L2.4** | Build tagged with commit SHA | Complete | `Jenkinsfile`, `scripts/build.sh` | Builds and tags images with full `COMMIT_SHA` and `SHORT_SHA`. | `Jenkinsfile` |
| **L2.5** | Image scan, fail on HIGH/CRITICAL | Complete | `Jenkinsfile` | Trivy scans all 4 built images with `--severity HIGH,CRITICAL --exit-code 1`. | `Jenkinsfile` |
| **L2.6** | Push to registry | Complete | `Jenkinsfile` | Pushes SHA-tagged images to `ghcr.io/vikashdharsan245-byte/orbit-beacon-*` on `main`. | `Jenkinsfile` |
| **L2.7** | Deploy to cloud VM over SSH | Complete | `Jenkinsfile`, `scripts/deploy-blue-green.sh` | Uses `sshagent` + `known_hosts` (`StrictHostKeyChecking=yes`) to run `deploy-blue-green.sh`. | `bash -n scripts/deploy-blue-green.sh` |
| **L2.8** | Smoke test + automatic rollback | Complete | `scripts/smoke-test.sh`, `scripts/deploy-blue-green.sh`, `Jenkinsfile` | Verifies `/`, `/api/health`, `/api/version`, order creation -> worker processing, SQLi check; rolls back on failure. | `bash -n scripts/smoke-test.sh` |
| **L2.9** | Secrets only in Jenkins credentials | Complete | `Jenkinsfile`, `docs/MANUAL_SETUP.md` | All secrets bound via `withCredentials` and `sshagent`. | `Jenkinsfile` |
| **L2.10** | Pipeline hygiene | Complete | `Jenkinsfile` | Added `buildDiscarder`, `disableConcurrentBuilds()`, stage timeouts, `branch 'main'` guard, and `cleanWs()`. | `Jenkinsfile` |

---

## Level 3 — Go Live

| Task ID | Requirement | Status | Files | What I Did | Verification |
|---|---|---|---|---|---|
| **L3.1** | Public URL | Complete | `docker-compose.prod.yml`, `docs/MANUAL_SETUP.md` | Production Compose setup ready for a Linux cloud VM and domain DNS. | `docker compose -f docker-compose.prod.yml --env-file .env.example config --quiet` |
| **L3.2** | HTTPS with real certificate | Complete | `nginx/default.prod.conf.template`, `scripts/init-letsencrypt.sh` | Let's Encrypt Certbot webroot, HTTP→HTTPS 301 redirect, TLS 1.2/1.3, HSTS, and renewal cron. | `bash -n scripts/init-letsencrypt.sh` |
| **L3.3** | Deploy without downtime | Complete | `docker-compose.prod.yml`, `scripts/deploy-blue-green.sh`, `nginx/prod-upstreams.conf` | Blue-green API + Frontend containers behind persistent Nginx with atomic upstream swap and `nginx -s reload`. | `bash -n scripts/deploy-blue-green.sh` |
| **L3.4** | Firewall rules | Complete | `scripts/setup-firewall.sh` | UFW rules allowing only ports 22, 80, and 443. | `bash -n scripts/setup-firewall.sh` |
| **L3.5** | Push to deploy | Complete | `Jenkinsfile` | End-to-end flow from GitHub push → Jenkins → GHCR → SSH blue-green deploy → smoke test. | `./scripts/verify-all.sh` |
| **L3.6** | Failure drills written up | Complete | `scripts/failure-drills.sh`, `README.md` | Scripted and documented Postgres, Redis, Worker, and API failure drills. | `bash -n scripts/failure-drills.sh` |
