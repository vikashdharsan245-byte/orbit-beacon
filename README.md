# Orbit Beacon (ArachNITT)

This is my DevOps induction implementation for **ArachNITT**, the order tracking system at Orbit Express. It covers **Level 0** (security & reliability audit), **Level 1** (Dockerfiles, Compose, Nginx, health checks, build metadata), **Level 2** (Jenkins CI/CD pipeline with Gitleaks, Trivy, GHCR, SSH deploy, smoke tests, and rollback), and **Level 3** (production blue-green deployment, Let's Encrypt HTTPS, firewall rules, and failure drills).

---

## 1. How It Works

1. The **Frontend** (`services/frontend`) serves the order board UI through **Nginx**.
2. Submitting an order calls `POST /api/orders` through **Nginx** to the **API** (`services/api`).
3. The **API** validates the payload, saves the order in **PostgreSQL**, and pushes an event onto the Redis list `order_events`.
4. The **Worker** (`services/worker`) atomically moves the event via `BLMOVE` to `order_events_processing`, calculates an ETA, updates the order in **PostgreSQL** (`placed` → `preparing`), and removes the completed event.

---

## 2. Architecture & Network Isolation

```mermaid
flowchart LR
    User["Browser / Client"] -->|"HTTP :8080 (dev) / HTTPS :443 (prod)"| Nginx["Nginx Reverse Proxy"]

    subgraph FrontendNet["frontend network (bridge)"]
        Nginx -->|"/"| Frontend["Frontend (:8080)"]
        Nginx -->|"/api/*"| API["Express API (:3000)"]
    end

    subgraph BackendNet["backend network (bridge, internal: true)"]
        API -->|"SQL :5432"| Postgres[("PostgreSQL 16.4")]
        API -->|"LPUSH :6379"| Redis[("Redis 7.2.5")]
        Worker["Worker"] -->|"BLMOVE / DLQ"| Redis
        Worker -->|"UPDATE"| Postgres
    end
```

- Only `nginx` publishes host ports (`${PUBLIC_HTTP_PORT:-8080}:8080` locally; `80` and `443` in production).
- `postgres`, `redis`, `api`, `worker`, and `frontend` publish zero host ports.
- `backend` is marked `internal: true`, isolating PostgreSQL and Redis from external access.

---

## 3. Repository Structure

```text
orbit-beacon/
├── Jenkinsfile                     # Declarative CI/CD pipeline (Level 2)
├── .gitleaks.toml                  # Narrowly scoped allowlist for removed historical .env.production
├── docker-compose.yml              # Local full-stack orchestration (Level 1)
├── docker-compose.prod.yml         # Production blue-green orchestration (Level 3)
├── .env.example                    # Environment variable template (safe placeholders)
├── nginx/
│   ├── Dockerfile                  # Pinned non-root Nginx image
│   ├── nginx.conf                  # Gzip, rate limiting, non-root temp paths
│   ├── default.conf                # Local reverse proxy, caching, security headers, 50x
│   ├── default.prod.conf.template  # Production HTTPS + HTTP->HTTPS redirect template
│   ├── prod-upstreams.conf         # Blue/green upstream target swapped on deploy
│   └── 50x.html                    # Custom error page
├── services/
│   ├── api/                        # Express API, transactional migrations, unit & integration tests
│   ├── frontend/                   # Static site, SHA-256 asset fingerprinting build.js, security tests
│   └── worker/                     # Reliable Redis->Postgres worker, exponential backoff, DLQ, tests
├── scripts/
│   ├── build.sh                    # Resolves Git SHA, UTC build time, GitHub username & builds images
│   ├── check-image-sizes.sh        # Enforces image size limits
│   ├── lint.sh                     # JS syntax lint, unit tests, shellcheck/bash -n, compose & nginx -t
│   ├── smoke-test.sh               # End-to-end health, version, order flow & SQLi verification
│   ├── deploy-blue-green.sh        # Zero-downtime blue-green cutover + automatic rollback
│   ├── init-letsencrypt.sh         # Certbot TLS provisioning
│   ├── setup-firewall.sh           # UFW firewall rules (22, 80, 443 only)
│   ├── failure-drills.sh           # Controlled Postgres, Redis, Worker & API failure drills
│   └── verify-all.sh               # Full local verification runner
└── docs/
    ├── TASK_TRACKER.md             # L0.1-L3.6 checklist
    ├── MANUAL_SETUP.md             # External Jenkins, GHCR, VM, DNS & secret rotation steps
    ├── DEMO_GUIDE.md               # Live demo commands & talking points
    └── PI_PREPARATION.md           # Concept notes & 60 interview Q&As
```

---

## 4. Prerequisites

- Docker Engine + Docker Compose v2
- Node.js 18+ (tested with Node v24.20.0)
- `curl`, `jq`, `git`
- For CI/CD & Production: Jenkins, GitHub PAT (`write:packages`), Gitleaks, Trivy, Linux cloud VM (Ubuntu 24.04), and a domain name for Let's Encrypt.

---

## 5. Local Setup & Verification

```bash
# 1. Create local .env from template and set passwords/secrets
cp .env.example .env

# 2. Build images with real COMMIT_SHA, UTC BUILD_TIME, and GITHUB_USERNAME
./scripts/build.sh

# 3. Verify image size budgets
./scripts/check-image-sizes.sh

# 4. Start the full stack and wait for all 6 services to become healthy
docker compose up -d --wait
docker compose ps

# 5. Run end-to-end smoke tests
./scripts/smoke-test.sh http://localhost:8080
```

---

## 6. Environment Variable Reference

| Variable | Purpose | Example / Default |
|---|---|---|
| `POSTGRES_DB`, `POSTGRES_USER`, `POSTGRES_PASSWORD` | PostgreSQL database & credentials | `beacon` / `beacon` / placeholder |
| `REDIS_PASSWORD` | Redis `requirepass` secret | placeholder |
| `JWT_SECRET` | API secret validated at startup | placeholder |
| `ALLOWED_ORIGINS` | Allowed CORS origins | `http://localhost:8080` |
| `HEALTHCHECK_TIMEOUT_MS` | Timeout for `/health` DB/Redis checks | `2000` |
| `API_BASE_URL` | Frontend build-time API path | `/api` |
| `WORKER_MAX_ATTEMPTS`, `WORKER_BASE_BACKOFF_MS` | Worker retry count and base backoff | `5`, `1000` |
| `PUBLIC_HTTP_PORT` | Host port mapped to Nginx `:8080` | `8080` |
| `GITHUB_USERNAME` | Build-time username for `/version` | `vikashdharsan245-byte` |

---

## 7. Docker Architecture & Image Sizes

- **Multi-stage Node builds (`api`, `worker`, `frontend`):** Based on pinned `node:22.11.0-alpine3.20`, running as non-root `USER node`, with `.dockerignore` files excluding `node_modules`, `.env`, and docs.
- **Single-stage Nginx (`nginx/Dockerfile`):** Based on pinned `nginx:1.27.3-alpine`, running as non-root `USER nginx`. Multi-stage is unnecessary here because Nginx has no build or compilation step.
- **Build Metadata:** `scripts/build.sh` passes `COMMIT_SHA`, `BUILD_TIME`, and `GITHUB_USERNAME` as build args into `ENV` inside the API image; `docker-compose.yml` does not override them at runtime.

| Service | Measured Size | Limit | Status |
|---|---|---|---|
| `api` | 55.38 MB | 250 MB | PASS |
| `worker` | 54.55 MB | 250 MB | PASS |
| `frontend` | 54.26 MB | 250 MB | PASS |
| `nginx` | 20.80 MB | 60 MB | PASS |
| `postgres` | 99.18 MB | 350 MB | PASS |
| `redis` | 16.79 MB | 80 MB | PASS |

---

## 8. Nginx Configuration

- **API Routing:** `location ^~ /api/` prevents static asset regexes from matching `/api/*.js` or `/api/*.css`.
- **Caching:** `services/frontend/build.js` fingerprints `app.<hash>.js` and `style.<hash>.css` so they can be cached `public, max-age=31536000, immutable`, while unfingerprinted assets use `must-revalidate`, and `/env.js`, `index.html`, and `/api/` use `no-store`.
- **Security & Performance:** `server_tokens off`, gzip compression, rate limiting (`10r/s`, `burst=20 nodelay`, HTTP `429`), security headers (`CSP`, `X-Frame-Options: DENY`, `X-Content-Type-Options: nosniff`, `Referrer-Policy`), and custom `50x.html` preserving upstream status codes.

---

## 9. CI/CD Pipeline (Level 2)

```mermaid
flowchart LR
    GH["GitHub Push (main)"] -->|Webhook| J["Jenkins Checkout + Metadata"]
    J --> Lint["Lint & Unit Tests (scripts/lint.sh)"]
    Lint --> GL["Gitleaks Secret Scan"]
    GL --> Build["Docker Build (SHA tags) + Size Check"]
    Build --> Trivy["Trivy Scan (Fail on HIGH/CRITICAL)"]
    Trivy --> Push["Push to GHCR"]
    Push --> SSH["SSH Blue-Green Deploy (StrictHostKeyChecking=yes)"]
    SSH --> Smoke["Smoke Test (scripts/smoke-test.sh)"]
    Smoke -->|Pass| Done["Live Traffic on New SHA"]
    Smoke -->|Fail| RB["Auto-Rollback to Previous Color/SHA"]
```

- **Pipeline Hygiene (`Jenkinsfile`):** `disableConcurrentBuilds()`, `buildDiscarder`, stage `timeout()`s, `branch 'main'` deployment guard, and `cleanWs()`.
- **Credentials & Webhook:** Setup instructions are in [docs/MANUAL_SETUP.md](docs/MANUAL_SETUP.md).

---

## 10. Production Deployment, HTTPS & Zero-Downtime (Level 3)

```mermaid
sequenceDiagram
    participant N as Nginx (:80/:443)
    participant B as Blue (Active)
    participant G as Green (Candidate)
    Note over N,B: Active traffic served by Blue
    G->>G: Start api-green & frontend-green + wait healthy
    N->>N: Update nginx/prod-upstreams.conf -> Green
    N->>N: nginx -t && nginx -s reload
    N->>G: Run scripts/smoke-test.sh
    Note over B: Stop old Blue containers (image kept for rollback)
```

- **HTTPS:** [nginx/default.prod.conf.template](nginx/default.prod.conf.template) + [scripts/init-letsencrypt.sh](scripts/init-letsencrypt.sh) configure Let's Encrypt Certbot webroot, 301 HTTP→HTTPS redirect, TLS 1.2/1.3, HSTS, and renewal cron (with GID `101` read permissions for the non-root Nginx container).
- **Firewall:** [scripts/setup-firewall.sh](scripts/setup-firewall.sh) configures UFW to allow only ports `22`, `80`, and `443`.
- **Single Worker:** Only one active `worker` runs at a time so two workers don't race on `order_events`.
- **Rollback Limitation:** `./scripts/deploy-blue-green.sh --rollback` restores the previous healthy color and tag automatically, but irreversible SQL migrations (e.g., `DROP COLUMN`) cannot be undone by container rollback.

---

## 11. Risk Table (Level 0 + Level 1 Audit)

| ID | Description | Affected File(s) | Severity | How Discovered | What I Changed | Verification | Remaining Limitations |
|---|---|---|---|---|---|---|---|
| R01 | `.env.production` tracked in initial Git commit | `services/api/.env.production` (history) | High | `git ls-files` & `git log` | Removed from HEAD; added `.gitignore` & `.gitleaks.toml` | `git ls-files \| grep .env` | Present in historical commits `753b60b`/`6198796`; rotate old secrets |
| R02 | Hardcoded credentials in source | `services/api/src/config.js`, `worker/src/index.js` | High | Code audit | Externalized to required env vars with startup checks | `npm test` | Requires `.env` at runtime |
| R03 | SQL injection in status filter | `services/api/src/index.js` | High | Code audit | Parameterized `$1` query + `isValidStatus` allowlist | `utils.test.js` | None |
| R04 | Unsafe `innerHTML` rendering (XSS) | `services/frontend/src/app.js` | High | Code audit | Replaced with `textContent` / safe DOM nodes | `security.test.js` | None |
| R05 | Unbounded worker memory allocation | `services/worker/src/index.js` | High | Code audit | Removed 256 KB buffer & unbounded history array | Code review | None |
| R06 | Secrets printed in logs | `services/api/src/index.js`, `Jenkinsfile` | High | Code audit | Redacted logs; `withCredentials` masking in Jenkins | Code review | None |
| R07 | Stack traces exposed to clients | `services/api/src/index.js` | High | Code audit | Generic JSON error responses; details logged server-side | Code review | None |
| R08 | Migrations lacked tracking & `initdb.d` conflict | `services/api/src/migrate.js`, `docker-compose.yml` | Medium | Compose + code audit | Removed `initdb.d` mount; API runs `runMigrations()` on startup | `npm run lint` | Irreversible SQL needs manual down-migration |
| R09 | Frontend API URL hardcoded to localhost | `services/frontend/build.js` | Medium | Code audit | Default `/api` via `API_BASE_URL`; `env.js` served `no-store` | `npm run build` | None |
| R10 | Path traversal in static server | `services/frontend/safe-path.js` | High | Code audit | `path.resolve` boundary check + null-byte/decode guards | `security.test.js` | None |
| R11 | Unrestricted CORS | `services/api/src/index.js` | Medium | Code audit | `ALLOWED_ORIGINS` allowlist | Config review | None |
| R12 | `/health` & worker heartbeat gave false positives | `api/src/index.js`, `worker/src/index.js` | Medium | Code + healthcheck audit | API checks Postgres+Redis with 2s timeout; worker heartbeat updates only on Redis+DB success | `npm run lint` | Test live via `failure-drills.sh` |
| R13 | Worker lacked backoff & reliable ack | `services/worker/src/index.js` | Medium | Code audit | `BLMOVE` + `recoverInFlight()` + exponential backoff + DLQ | `process.test.js` | At-least-once delivery |
| R14 | Incomplete request validation | `services/api/src/utils.js` | Medium | Code audit | Type, trim, length, and object checks | `utils.test.js` | None |
| R15 | Build metadata overridden to `unknown` at runtime | `docker-compose.yml` | Medium | Compose audit | Removed runtime `COMMIT_SHA`/`BUILD_TIME`/`GITHUB_USERNAME` overrides | `./scripts/build.sh --print-meta` | None |
| R16 | Nginx regex precedence & stale JS/CSS caching | `nginx/default.conf`, `frontend/build.js` | Medium | Nginx audit | Added `^~ /api/`, fingerprinted JS/CSS in `build.js`, `must-revalidate` for unfingerprinted | `npm run build` | None |

---

## 12. Decision Log

1. **Removed `initdb.d` mount and ran `migrate.js` in API `main()`:** Ensures existing `postgres_data` volumes receive new migrations and `schema_migrations` stays accurate.
2. **Removed build metadata vars from Compose `environment:`:** Prevents `unknown` runtime values from overwriting `ARG`/`ENV` baked into the API image.
3. **Fingerprinted JS/CSS in `services/frontend/build.js`:** Enables 1-year `immutable` caching for hashed bundles while keeping `env.js` and `index.html` `no-store`.
4. **Used `location ^~ /api/` in Nginx:** Stops static asset regexes from hijacking `/api/*` endpoints.
5. **Updated worker heartbeat only on Redis `BLMOVE` + Postgres `SELECT 1` success:** Prevents a stalled worker from reporting healthy.
6. **Kept `nginx/Dockerfile` single-stage:** No build step exists for Nginx, so multi-stage adds no benefit.
7. **Blue-green API/Frontend with a single active Worker:** Zero-downtime HTTP cutover via `nginx -s reload` without duplicate queue consumers.
8. **Narrow `.gitleaks.toml` allowlist instead of rewriting Git history:** Preserves commit history while failing on any new secret and rotating old credentials.

---

## 13. Failure Drills & Failure Analysis

Controlled local failure drills are scripted in [scripts/failure-drills.sh](scripts/failure-drills.sh) (to be executed on a Docker host; not yet run live in this environment):

1. **PostgreSQL Unavailability:** Stopping `postgres` causes `/api/health` to return `503` within 2s (`HEALTHCHECK_TIMEOUT_MS=2000`); starting `postgres` restores `200`.
2. **Redis Unavailability:** Stopping `redis` causes `/api/health` to return `503` and pauses worker heartbeat updates (`worker` becomes `unhealthy` after 30s); starting `redis` restores `200`.
3. **Worker Failure:** Creating an order while `worker` is stopped queues the event in `order_events`; starting `worker` drains the queue and updates the order to `preparing`.
4. **Container Crashes (API / Worker / Nginx):** Killing `api`, `worker`, or `nginx` triggers `restart: unless-stopped`. On `worker` crash, `recoverInFlight()` moves any stranded items from `order_events_processing` back to `order_events` on startup.
5. **Registry Unavailability (GHCR):** If GHCR is unreachable during `deploy-blue-green.sh` (`docker compose pull`), the script exits before touching the running active color or Nginx upstreams, so live production traffic continues unaffected. **Limitation:** A new commit cannot be deployed until registry connectivity recovers.
6. **VM Reboot:** On VM reboot, Docker restarts all containers with `restart: unless-stopped` following `depends_on: condition: service_healthy`. Named volumes (`postgres_data`, `redis_data`) preserve database rows and AOF-persisted Redis queues, `runMigrations()` skips already-applied migrations in `schema_migrations`, and `recoverInFlight()` requeues any interrupted jobs. **Limitation:** Single-VM downtime occurs for the duration of the host reboot (~30–60s).

---

## 14. Verification Evidence & Task Matrix

### Locally Executed & Verified
- `./scripts/lint.sh`: JS syntax lint (`node --check`) passed on `api`, `worker`, `frontend`; unit tests passed (`api`: 8 passed, 1 skipped integration test requiring `RUN_INTEGRATION=1`; `worker`: 4 passed; `frontend`: 7 passed); `bash -n` passed on all 9 scripts; `docker compose config --quiet` passed.
- `./scripts/build.sh --print-meta`: Resolved `COMMIT_SHA`, UTC `BUILD_TIME`, and `GITHUB_USERNAME=vikashdharsan245-byte`.
- `docker compose -f docker-compose.prod.yml --env-file .env.example config --quiet`: Valid (with commit-SHA tags required, no `:latest` fallback).
- `cd services/frontend && npm run build && npm test`: Fingerprinted JS/CSS assets built and 7 security tests passed.

### Implemented but Externally Unverified (Requires Docker Host / Cloud VM / Jenkins)
- Live `docker compose build` / `docker compose up -d` and runtime `curl` checks against Nginx, `/api/health`, `/api/version`, and `scripts/failure-drills.sh`.
- Jenkins pipeline execution (`Jenkinsfile`), Gitleaks, Trivy scans, GHCR push, and GitHub webhook trigger.
- Cloud VM deployment (`scripts/deploy-blue-green.sh`), UFW firewall (`scripts/setup-firewall.sh`), and Let's Encrypt TLS certificate issuance (`scripts/init-letsencrypt.sh`).

### Credential Rotation Status
- Historical `services/api/.env.production` (commits `753b60b` / `6198796`) was removed from `HEAD` and allowlisted narrowly in `.gitleaks.toml`. Rotation/revocation steps for the old database password, Redis password, JWT secret, and GitHub token are documented in [docs/MANUAL_SETUP.md](docs/MANUAL_SETUP.md) without displaying any secret values.

- Full checklist: [docs/TASK_TRACKER.md](docs/TASK_TRACKER.md) | Demo script: [docs/DEMO_GUIDE.md](docs/DEMO_GUIDE.md) | PI prep: [docs/PI_PREPARATION.md](docs/PI_PREPARATION.md).

---

## 15. Troubleshooting

- **`/api/version` returns `unknown`:** Build with `./scripts/build.sh` and ensure `COMMIT_SHA` is not set in `.env`.
- **Worker `unhealthy`:** Check `docker compose logs worker` to see whether Redis or Postgres is unreachable.
- **Nginx `502`/`504`:** Run `docker compose ps` to confirm `api` and `frontend` are healthy.
- **HTTP `429`:** Requests exceeded `10r/s` (`burst=20`) on `/api/`.
