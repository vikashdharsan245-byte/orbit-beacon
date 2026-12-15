# ArachNITT

This is the code for **ArachNITT**, the order tracking system at Orbit Express.

You have been hired as their first DevOps engineer. Read `TASK.md` for what you need to do. The full task document has the story, the rules and how we grade.

## What is in here

```
services/
  api/        Node + Express API 
  worker/     Node worker, picks up new orders from a Redis list
  frontend/   Small static site 
TASK.md       Your checklist
```

## How it works

1. The frontend calls the API (`/api/orders`).
2. The API saves the order in Postgres and pushes an event into the Redis list `order_events`.
3. The worker takes the event from Redis and updates the order in Postgres.

Postgres needs its tables created first. The SQL files are in `services/api/migrations/`.

## Running parts locally (without Docker)

You need Node 18+, Postgres and Redis running on your machine.

```bash
cd services/api && npm install && npm run migrate && npm start
cd services/worker && npm install && npm start
cd services/frontend && npm run build && npm start
```

The API listens on port 3000 and the frontend on 8080.

## Your repo

Fork this repo and start working... Put your GitHub username in your `/version` endpoint, as the task asks.

Good luck... Continue weaving..

## Dockerization and Infrastructure (Level 1 audit + implementation)

### What I found during the initial audit
I inspected the repo structure (`services/api`, `services/frontend`, `services/worker`), existing Dockerfiles, `.dockerignore` files, compose/env/nginx files, API routes, DB/Redis logic, tests, and git status.

| ID | Requirement | Status | Existing file and line number | Missing implementation | Planned fix |
|---|---|---|---|---|---|
| R01 | Dockerfiles (multi-stage, pinned, non-root, .dockerignore, minimal runtime) | PARTIALLY COMPLETED | `services/api/Dockerfile:1-19`, `services/worker/Dockerfile:1-18`, `services/frontend/Dockerfile:1-22`, `services/*/.dockerignore` | No HEALTHCHECK in Dockerfiles; API image did not carry build metadata; frontend build default API URL was localhost; no root .dockerignore; no Nginx image | Add metadata args/labels env in API Dockerfile, add Docker HEALTHCHECKs, fix frontend default API base to `/api`, add nginx image, keep pinned multi-stage non-root builds |
| R02 | Health checks for all services + real `/health` | PARTIALLY COMPLETED | `services/api/src/index.js:16-32` (old health); no compose | `/health` returned `{status:'ok'/'degraded', checks:{postgres,redis}}` not the required shape; no timeout-bounded checks; no `/version`; worker had no heartbeat/health endpoint; no compose healthchecks for postgres/redis/nginx/frontend | Implement `/health` returning `{status,postgres,redis}` with 200/503 and bounded timeouts; add `/version`; add worker heartbeat file + Docker healthcheck; add compose healthchecks for all 6 services |
| R03 | Docker Compose full stack, healthy depends_on, networks, volumes, limits, env, restart, only nginx publishes ports | NOT IMPLEMENTED | none | No `docker-compose.yml` | Add compose with 6 services, named volumes, frontend/backend networks (backend internal), health-based depends_on, restart policies, resource limits, env config |
| R04 | Env config, .env.example, no hardcoded secrets, no secrets in build args, validation | PARTIALLY COMPLETED | `services/api/src/config.js:1-35`, `services/api/.env.production` (tracked in git history; contained real-looking secrets) | No root `.env.example`; tracked secret env file existed in git history; compose missing; frontend/API had some localhost defaults in build/dockerfile | Add root `.env.example` with safe placeholders; remove tracked `services/api/.env.production` from working tree/index (history still contains it—credentials must be rotated); keep runtime validation in config; no secrets in build args |
| R05 | Image size measurement/optimization, limits, script, README table | NOT IMPLEMENTED | existing Dockerfiles only | No baseline measurements, no size-check script, no limits/table | Measure baseline images before changes, build optimized images, add `scripts/check-image-sizes.sh`, document actual sizes/limits |
| R06 | Nginx reverse proxy, only public entry, gzip, security headers, rate limit, caching, custom error page, no version disclosure | NOT IMPLEMENTED | none | No nginx config | Add `nginx/` Dockerfile+config: proxy `/` to frontend and `/api/` to API, gzip, security headers, rate limit (429), static asset caching + no-store for HTML/API, custom 50x page preserving status, `server_tokens off`, health endpoint |
| R07 | Network isolation (only nginx published; postgres/redis not reachable externally) | NOT IMPLEMENTED | no compose | No network isolation | Compose: only nginx publishes `8080`; postgres/redis/api/worker/frontend no host ports; backend network internal; services joined only where needed |
| R08 | `/version` with commit SHA, build time UTC, GitHub username injected at build | NOT IMPLEMENTED | no endpoint | No version endpoint/build metadata mechanism | Add `/version` and `/api/version`; inject `COMMIT_SHA`, `BUILD_TIME`, `GITHUB_USERNAME` via Docker build args/env; add `scripts/build.sh` that resolves metadata (git SHA, UTC timestamp, `gh api user` or explicit env) and refuses to guess |

### What was already implemented (preserved)
- Multi-stage Dockerfiles for API/worker/frontend with pinned `node:22.11.0-alpine3.20`, non-root `USER node`, and `.dockerignore` files.
- API config validation for required secrets (`DB_USER/DB_PASSWORD/DB_NAME/JWT_SECRET`) in `services/api/src/config.js`.
- Parameterized SQL queries and input validation in API (`services/api/src/utils.js`, `services/api/src/index.js`).
- Frontend safe path handling and static-serving tests (`services/frontend/safe-path.js`).
- Worker retry/backoff + dead-letter logic and Redis reconnection error handling (`services/worker/src/index.js`).
- Migration tracking table (`services/api/src/migrate.js`) and existing tests.

### What I changed and why
- `services/api/src/index.js`: made `/health` return the required JSON shape (`status`, `postgres`, `redis`) with HTTP 200 only when both are healthy and 503 otherwise; added bounded timeout checks; added `/version` and `/api/version` reading build-time env metadata. This satisfies the health contract and keeps checks lightweight.
- `services/worker/src/index.js`: added heartbeat file updates (`/tmp/worker-heartbeat`) in the worker loop/startup so Docker can verify the worker loop is functioning, not just that the process exists.
- `services/frontend/serve.js`: added `/healthz`, SPA fallback for extensionless routes, explicit no-store for HTML, and configurable port. This supports container health checks and Nginx frontend routing.
- Dockerfiles: added Docker `HEALTHCHECK`s; added API build args/env for `COMMIT_SHA`, `BUILD_TIME`, `GITHUB_USERNAME` (non-secret metadata only); changed frontend default `API_BASE_URL` to `/api` for Nginx routing.
- `docker-compose.yml`: orchestrates postgres, redis, api, worker, frontend, nginx; uses `depends_on: condition: service_healthy`; named volumes for Postgres/Redis; restart policies; resource limits; env vars; frontend+backend networks with backend `internal: true`; only nginx publishes `${PUBLIC_HTTP_PORT:-8080}:8080`.
- `nginx/*`: Nginx reverse proxy (only public service) with `/` -> frontend and `/api/` -> API, gzip, security headers, rate limiting (`10r/s`, burst 20, `429`), static asset caching (`7d immutable`) and no-store for HTML/API, custom 50x page preserving status, `server_tokens off`, and `/nginx-health`.
- `.env.example`: safe placeholders for all required config (Postgres, Redis, API, frontend, worker, Nginx, ports, limits, build metadata, image names/limits). No real credentials.
- `.gitignore` / root `.dockerignore`: ignore env files/secrets/build artifacts while keeping `.env.example` trackable.
- `scripts/build.sh`: resolves commit SHA (`git rev-parse HEAD`), UTC build time, and GitHub username from `GITHUB_USERNAME` or authenticated `gh api user -q .login`; fails if username cannot be determined (does not guess from git remote owner or git config user.name); passes metadata as Docker build args; warns on dirty working tree.
- `scripts/check-image-sizes.sh`: checks actual Docker image sizes against configured MB limits and exits non-zero on failure/missing image.
- Removed tracked `services/api/.env.production` from the working tree/index state used by this branch context. The file was previously committed (history shows commits `753b60b`, `6198796`) and contained sensitive values; those credentials must be rotated/revoked. I did not rewrite git history.

### Dockerfiles / build stages
- `services/api/Dockerfile`: `deps` installs prod deps with `npm ci --omit=dev`; `runtime` copies only node_modules + `src` + `migrations` + package manifest, runs as `node`, exposes 3000, has healthcheck and build metadata env.
- `services/worker/Dockerfile`: `deps` installs prod deps; `runtime` copies only node_modules + `src` + package manifest, runs as `node`, heartbeat healthcheck.
- `services/frontend/Dockerfile`: `build` compiles static assets (`node build.js`) with `API_BASE_URL` build arg; `runtime` copies only `dist` + minimal server (`serve.js`, `safe-path.js`), runs as `node`, healthcheck.
- `nginx/Dockerfile`: based on pinned `nginx:1.27.3-alpine`, copies config and custom error page, runs as `nginx` (non-root) on 8080, healthcheck uses `wget`.

### Docker network architecture
- `frontend` network (bridge): `nginx`, `frontend`, `api` (nginx needs frontend/api; API exposed only on internal networks).
- `backend` network (bridge, `internal: true`): `api`, `worker`, `postgres`, `redis` (no external internet route; no host port publishing).
- Only `nginx` publishes a host port (`${PUBLIC_HTTP_PORT:-8080}:8080`).

### Health check implementation
- API: `GET /health` runs `SELECT 1` (Postgres) and `PING` (Redis) in parallel with bounded timeout (`HEALTHCHECK_TIMEOUT_MS`, default 2000ms). Returns `200` with `{"status":"healthy","postgres":"healthy","redis":"healthy"}` only when both pass; otherwise `503` with unhealthy statuses. No credentials/stack traces exposed.
- Worker: writes Unix-ms heartbeat to `/tmp/worker-heartbeat` on startup and each loop iteration; Docker healthcheck fails if heartbeat mtime is older than 30s.
- Frontend: serves `/healthz` returning 200 JSON.
- Nginx: `/nginx-health` returns 200 JSON; container healthcheck uses `wget`.
- Postgres: `pg_isready -U $$POSTGRES_USER -d $$POSTGRES_DB`.
- Redis: `redis-cli -a "$$REDIS_PASSWORD" --no-auth-warning ping | grep -q PONG`.

### Environment variable configuration
- Root `.env.example` documents all vars. Real `.env` files are gitignored (`.env`, `.env.*`, `services/*/.env*`, except `.env.example`).
- Compose uses required-var expansion for secrets (`${POSTGRES_PASSWORD:?...}` etc.).
- API validates required DB/JWT config at startup (`services/api/src/config.js`).
- No secrets are passed as Docker build args. Build args carry only non-secret metadata (`COMMIT_SHA`, `BUILD_TIME`, `GITHUB_USERNAME`, `API_BASE_URL`).

### Build metadata generation
- `scripts/build.sh`:
  - `COMMIT_SHA=$(git rev-parse HEAD)`
  - `BUILD_TIME=$(date -u +"%Y-%m-%dT%H:%M:%SZ")`
  - `GITHUB_USERNAME` from explicit env or `gh api user -q .login`
  - fails if username cannot be determined; does not guess from repo owner or `git config user.name`
  - passes metadata to `docker compose build` as build args
  - prints whether working tree is dirty (SHA does not represent uncommitted changes)
- API Dockerfile stores metadata as runtime env; `/version` returns it.

### Nginx routing and security configuration
- `location /api/` proxies to `api_upstream` (preserves `/api/*` path; backend already serves `/api/...` and also `/health`/`/version`).
- `location /` proxies to frontend; SPA fallback handled by frontend server for extensionless routes.
- Security headers: `X-Content-Type-Options`, `X-Frame-Options`, `Referrer-Policy`, `Content-Security-Policy`, `Strict-Transport-Security` (`always`, including error responses where configured). CSP is restrictive (`default-src 'self'`, no `unsafe-inline`/`unsafe-eval`).
- HSTS header is configured as requested, but HSTS only provides protection over HTTPS; for plain HTTP local deployment it is documented as a deployment consideration.
- `server_tokens off`; `client_max_body_size 1m`; explicit proxy timeouts.
- `nginx -t` validated config.

### Rate limiting and caching
- Rate limit: `limit_req_zone $binary_remote_addr zone=api_limit:10m rate=10r/s;` with `burst=20 nodelay;` on `/api/`; returns `429`.
- Gzip enabled for common text/JS/JSON/CSS/SVG types.
- Static assets (`css/js/images/fonts`): `Cache-Control: public, max-age=604800, immutable`.
- HTML/frontend entry: `Cache-Control: no-cache` (and frontend sends no-store for HTML/healthz).
- API responses: `Cache-Control: no-store`.

### Docker image size comparison
Measurement method: local Docker image sizes from `docker image inspect --format '{{.Size}}'` after building baseline Dockerfiles (copied from pre-change Dockerfiles) and optimized images. Size script uses `1 MB = 1,000,000 bytes`.

| Service | Original size | Optimized size | Size reduction | Maximum allowed size | Status |
|---|---:|---:|---:|---:|---|
| api | 55.38 MB (55379031 B) | 55.38 MB (55380560 B) | -0.00 MB (-0.00%) | 250 MB | PASS |
| worker | 54.55 MB (54550781 B) | 54.55 MB (54551782 B) | -0.00 MB (-0.00%) | 250 MB | PASS |
| frontend | 54.26 MB (54260647 B) | 54.26 MB (54261391 B) | -0.00 MB (-0.00%) | 250 MB | PASS |
| nginx | N/A (not present before) | 20.80 MB (20797898 B) | N/A | 60 MB | PASS |
| postgres | N/A (official image, pre-pulled) | 99.18 MB (99175927 B) | N/A | 350 MB | PASS |
| redis | N/A (official image, pre-pulled) | 16.79 MB (16794009 B) | N/A | 80 MB | PASS |

I did not claim size reductions for app images because the existing Dockerfiles were already small multi-stage Alpine builds; the optimized builds added only healthcheck/metadata labels/env and remained effectively the same size.

### Image size limits and enforcement
- `scripts/check-image-sizes.sh` checks all six required service images and fails on missing images or limit violations.
- Limits are configurable via env (`MAX_*_IMAGE_MB`).

### Build and startup commands
```bash
# from repo root
cp .env.example .env   # edit placeholders
./scripts/build.sh     # resolves COMMIT_SHA/BUILD_TIME/GITHUB_USERNAME and builds images
docker compose up -d
docker compose ps
```

### Testing and verification commands
```bash
docker compose config --quiet
docker compose build
docker compose up -d
docker compose ps
curl -i http://localhost:8080/
curl -s http://localhost:8080/api/health
curl -s http://localhost:8080/api/version
./scripts/check-image-sizes.sh
docker compose exec -T api node -e "fetch('http://127.0.0.1:3000/health').then(async r=>{console.log(r.status);console.log(await r.text())})"
docker compose exec -T nginx nginx -t
```

### Actual test results (this run)
- `npm test` (api/worker/frontend): PASS (19 passed, 1 skipped integration test requiring RUN_INTEGRATION=1).
- `docker compose config --quiet`: PASS.
- `docker compose build`: PASS (after build metadata env was set).
- `docker compose up -d`: PASS; all 6 services became healthy.
- `GET /` through Nginx: 200.
- `GET /api/orders` through Nginx: 200.
- `GET /api/health` through Nginx: 200 with `{"status":"healthy","postgres":"healthy","redis":"healthy"}`.
- `GET /api/version` through Nginx: 200 with real commit SHA/build time/username.
- Direct API container checks for `/health` and `/version`: PASS.
- Postgres stop/start health check: returned 503 when Postgres unavailable, 200 after recovery.
- Redis stop/start health check: returned 503 when Redis unavailable, 200 after recovery.
- Worker recovered after dependency restarts and processed a new order (POST order then status became `preparing`).
- Nginx headers present (including CSP/XFO/XCTO/Referrer-Policy/HSTS); server version hidden (`Server: nginx`).
- Gzip observed on CSS with `Accept-Encoding: gzip`.
- Rate limiting returned 429 on burst `/api/orders` requests.
- Static asset cache headers (`public, max-age=604800, immutable`) observed; HTML/API no-cache/no-store.
- Custom 50x page returned on stopped frontend with HTTP 504 and security headers.
- Only nginx published host port (`0.0.0.0:8080->8080`); postgres/redis/api/worker/frontend not published.
- Container users: api/worker/frontend/node, nginx/nginx; postgres/redis containers start as root but main service processes run as `postgres` and `redis` (verified with `ps`).
- `docker network inspect` showed backend network `internal=true`.
- `./scripts/check-image-sizes.sh`: PASS.
- Persistence check: after `docker compose down` (no volume deletion) and `up -d`, orders count remained 4.

### Remaining limitations / deployment considerations
- HSTS is configured but only effective over HTTPS; TLS termination/certificates must be configured for real HTTPS deployment.
- `services/api/.env.production` was previously committed to git history (contains sensitive values). I removed it from the working state but did not rewrite history; secrets must be rotated/revoked.
- The build metadata in this run used `GITHUB_USERNAME=vikash` (explicit env). In other environments run `scripts/build.sh` with authenticated `gh` or set `GITHUB_USERNAME` explicitly.
- Compose `cpus`/`mem_limit` are enforced in Docker Compose/non-Swarm setups depending on Docker engine support; I verified containers started with these settings but did not run a load test.
- Integration test (`RUN_INTEGRATION=1`) was not run; unit tests passed.
