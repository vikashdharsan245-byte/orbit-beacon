# Orbit Beacon — Personal Interview (PI) Preparation

My study notes connecting every DevOps, networking, container, Nginx, CI/CD, and cloud deployment concept in Orbit Beacon to the actual files in this repository, followed by 60 interview questions and answers.

---

## Part 1: Concept Notes

### 1. Linux Fundamentals, Processes & Permissions
- **What & Why:** Linux isolates processes using UID/GID permissions and namespaces. Running containers as `root` increases the blast radius if an app is compromised.
- **In my repo:** `services/*/Dockerfile` (`USER node`), `nginx/Dockerfile` (`USER nginx`), `docker-compose.yml` (`security_opt: [no-new-privileges:true]`).
- **Failure mode:** Wrong directory ownership (e.g., `/var/cache/nginx`) causes `EACCES` crashes at startup.

### 2. Networking, TCP/IP, DNS, HTTP/HTTPS, TLS & SSH
- **What & Why:** DNS maps domains to IPs; HTTPS wraps HTTP in TLS for encryption and server identity; SSH secures remote VM deployment.
- **In my repo:** `nginx/default.prod.conf.template` (port 80 ACME challenge + 301 redirect to 443 TLS 1.2/1.3 + HSTS), `scripts/init-letsencrypt.sh`, `Jenkinsfile` (`sshagent` + `StrictHostKeyChecking=yes` with `deploy-known-hosts`).
- **Failure mode:** Expired TLS certs trigger browser warnings; disabling SSH host-key checking opens MITM risks.

### 3. Docker Images, Layers, Dockerfiles & Multi-Stage Builds
- **What & Why:** Docker images are stacked read-only layers. Multi-stage builds separate dependency installation/building from the minimal runtime image.
- **In my repo:** `services/api/Dockerfile`, `services/worker/Dockerfile`, `services/frontend/Dockerfile` (pinned `node:22.11.0-alpine3.20`, non-root `node`), `nginx/Dockerfile` (single-stage `nginx:1.27.3-alpine` because there is no build step).
- **Failure mode:** Missing `.dockerignore` leaks `.env` or `node_modules` into layers; unpinned `latest` tags break reproducibility.

### 4. Docker Volumes, Networks, Compose & Health Checks
- **What & Why:** Named volumes (`postgres_data`, `redis_data`) persist state across container restarts; `backend` network (`internal: true`) blocks external access to DB/Redis; `depends_on: condition: service_healthy` waits for real readiness.
- **In my repo:** `docker-compose.yml`, `services/api/src/index.js` (`/health` runs `SELECT 1` and `PING` with 2s `Promise.race` timeout), `services/worker/src/index.js` (`/tmp/worker-heartbeat` only updates when Redis `blMove` succeeds AND Postgres is reachable).

### 5. PostgreSQL, Migrations, Redis, Queues, Backoff & DLQ
- **Migrations (`services/api/src/migrate.js`):** Tracks applied `.sql` files in `schema_migrations`, runs each inside `BEGIN ... COMMIT` with `ROLLBACK` on error, and executes in API startup before `app.listen()`. I removed the `initdb.d` mount from `docker-compose.yml` so existing volumes still receive new migrations.
- **Reliable Queue (`services/worker/src/index.js`):** Uses `BLMOVE` (`order_events` → `order_events_processing`) so a crash mid-job doesn't drop events; `recoverInFlight()` requeues stranded items on startup. Failed jobs retry with exponential backoff (`baseBackoffMs * 2^(attempts-1)`) up to `WORKER_MAX_ATTEMPTS` (5) before moving to `order_events_dead`.
- **Delivery guarantee:** At-least-once delivery (the status update is idempotent).

### 6. Nginx: Reverse Proxy, Routing, Caching, Gzip, Rate Limiting & Security
- **In my repo:** `nginx/nginx.conf`, `nginx/default.conf`, `nginx/default.prod.conf.template`, `services/frontend/build.js`.
- **Key details:**
  - `location ^~ /api/` prevents static asset regexes from matching `/api/*.js` or `/api/*.css`.
  - `build.js` fingerprints `app.<hash>.js` and `style.<hash>.css` (`Cache-Control: public, max-age=31536000, immutable`), while `/env.js` and `index.html` use `no-store, no-cache, must-revalidate`.
  - `limit_req_zone` (`10r/s`, `burst=20 nodelay`, HTTP `429`), gzip, `server_tokens off`, security headers (`CSP`, `X-Frame-Options: DENY`, `X-Content-Type-Options: nosniff`, `Referrer-Policy`), and custom `50x.html`.

### 7. Jenkins CI/CD, Gitleaks, Trivy, GHCR, Blue-Green & Rollback
- **In my repo:** `Jenkinsfile`, `.gitleaks.toml`, `scripts/lint.sh`, `scripts/smoke-test.sh`, `scripts/deploy-blue-green.sh`, `docker-compose.prod.yml`.
- **Flow:** GitHub push webhook → `scripts/lint.sh` → Gitleaks (narrowly allowlists removed historical `.env.production`) → Docker build with `COMMIT_SHA` tags + `check-image-sizes.sh` → Trivy (`HIGH,CRITICAL` fail gate) → GHCR push → SSH blue-green deploy (`nginx/prod-upstreams.conf` + `nginx -s reload`) → `smoke-test.sh` → automatic rollback on failure.

---

## Part 2: 60 Interview Questions & Answers

### Beginner (1–20)

1. **What is the difference between a Docker image and a container?**
   An image is a read-only template of layers; a container is a running or stopped instance with a writable layer and isolated namespaces.
2. **Why do we use `.dockerignore`?**
   To keep `node_modules`, `.git`, `.env`, and docs out of the build context so builds are fast and secrets never enter image layers.
3. **Why shouldn't containers run as `root`?**
   Running as `node` or `nginx` limits the blast radius if an application vulnerability is exploited.
4. **What does `depends_on` with `condition: service_healthy` do?**
   Compose waits until the dependency's `HEALTHCHECK` passes before starting the dependent service.
5. **What is the difference between `EXPOSE` and `ports:`?**
   `EXPOSE` documents an internal container port; `ports:` publishes it on the host.
6. **Why is `backend` network marked `internal: true`?**
   It blocks containers on `backend` (Postgres, Redis, Worker) from external network access.
7. **What does `server_tokens off;` do in Nginx?**
   Hides the Nginx version number from response headers and error pages.
8. **Why run `nginx -t` before `nginx -s reload`?**
   To catch syntax errors before reloading so live traffic isn't disrupted.
9. **Difference between `Cache-Control: no-cache` and `no-store`?**
   `no-cache` requires revalidation before reuse; `no-store` forbids caching anywhere (used for API responses and `/env.js`).
10. **What is a reverse proxy?**
    A server (Nginx) in front of backend services handling TLS, routing, caching, compression, and rate limiting.
11. **Why pin base images like `node:22.11.0-alpine3.20`?**
    Ensures reproducible builds and avoids surprise breaking changes or new CVEs from `latest`.
12. **Difference between `/health` and `/version`?**
    `/health` tests live Postgres and Redis connectivity; `/version` reports `commit_sha`, `build_time`, and `github_username`.
13. **What is a Docker named volume?**
    Persistent storage (`postgres_data`, `redis_data`) managed by Docker that survives container removal.
14. **Why did I remove the `initdb.d` mount from Postgres?**
    `initdb.d` only runs on empty volumes and skips `schema_migrations`, so new migrations wouldn't apply to existing databases.
15. **What does `restart: unless-stopped` do?**
    Automatically restarts crashed containers or starts them on reboot unless manually stopped.
16. **How does a GitHub webhook trigger Jenkins?**
    GitHub sends an HTTP POST to `/github-webhook/` on push events, triggering the `githubPush()` pipeline.
17. **Why tag images with the Git commit SHA instead of only `latest`?**
    SHA tags are immutable and traceable to exact code, making rollbacks deterministic.
18. **What is UFW?**
    Uncomplicated Firewall on Ubuntu, configured in `scripts/setup-firewall.sh` to allow only ports 22, 80, and 443.
19. **Difference between HTTP 502, 503, and 504?**
    502 Bad Gateway (upstream connection/response error), 503 Service Unavailable (dependency unhealthy), 504 Gateway Timeout (upstream timed out).
20. **Why use SSH keys instead of passwords for deployment?**
    Keys are resistant to brute-force attacks and can be managed safely via Jenkins `sshagent`.

### Intermediate (21–45)

21. **Why did `/version` return `unknown` before, and how did I fix it?**
    `docker-compose.yml` had `COMMIT_SHA: ${COMMIT_SHA:-unknown}` under `api.environment`, overriding the image's build-time `ENV`. Removing those runtime overrides fixed it.
22. **How did Nginx `location` precedence risk breaking `/api/` routes?**
    Regex locations (`~* \.(css|js)$`) beat normal prefix locations (`location /api/`). Changing it to `location ^~ /api/` stops regex evaluation for `/api/*`.
23. **How does content fingerprinting prevent stale frontend deployments?**
    `build.js` hashes `app.js` and `style.css` into `app.<hash>.js` and `style.<hash>.css`. Changing code changes filenames, so `immutable` caching never serves stale assets while `index.html` and `env.js` stay `no-store`.
24. **Why was the original worker heartbeat unreliable?**
    `setInterval` refreshed `/tmp/worker-heartbeat` even when Redis `blMove` was failing. Now it updates only when Redis `blMove` succeeds and Postgres `SELECT 1` is healthy.
25. **How does the worker avoid losing jobs on a crash?**
    `BLMOVE` atomically moves the event to `order_events_processing`, and `LREM` only runs after Postgres `UPDATE` succeeds. `recoverInFlight()` requeues stranded items on startup.
26. **What delivery guarantee does the worker provide?**
    At-least-once delivery.
27. **How does exponential backoff work in the worker?**
    Retries wait `baseBackoffMs * 2^(attempts-1)` (1s, 2s, 4s, 8s...) before requeuing.
28. **When does an event move to `order_events_dead`?**
    After `WORKER_MAX_ATTEMPTS` (5) failures, or immediately on malformed JSON.
29. **How does `migrate.js` prevent partial or duplicate migrations?**
    It checks `schema_migrations` and runs each new `.sql` file plus the tracking `INSERT` inside a `BEGIN ... COMMIT` transaction with `ROLLBACK` on error.
30. **Why use `StrictHostKeyChecking=yes` with `deploy-known-hosts` in Jenkins?**
    Prevents Man-in-the-Middle attacks during SSH deployment.
31. **Difference between Gitleaks and Trivy?**
    Gitleaks scans code/Git history for secrets; Trivy scans container images for OS and npm CVEs.
32. **Why use `.gitleaks.toml` instead of rewriting Git history?**
    Rewriting history requires force-pushing; a narrow allowlist ignores only the already-removed historical `.env.production` while still blocking any new secrets.
33. **How does `limit_req zone=api_limit burst=20 nodelay;` work?**
    Allows 10 req/s per IP with an immediate burst of 20, returning HTTP `429` beyond that.
34. **Why use `Promise.race` in `checkPostgres` and `checkRedis`?**
    Bounds `/health` latency to `HEALTHCHECK_TIMEOUT_MS` (2000ms) so hung connections don't stall health checks.
35. **Why is `nginx/Dockerfile` single-stage?**
    There is no build step—only copying static configs and `50x.html`.
36. **How does `deploy-blue-green.sh` achieve zero downtime?**
    It starts and health-checks the candidate color, swaps `nginx/prod-upstreams.conf`, runs `nginx -s reload` (graceful worker reload), runs `smoke-test.sh`, and then updates the worker and stops the old color.
37. **Why keep only one active `worker` during blue-green?**
    Prevents duplicate workers from racing on `order_events` and saves RAM on small VMs.
38. **What happens if `smoke-test.sh` fails during deployment?**
    `deploy-blue-green.sh` immediately restores `nginx/prod-upstreams.conf` to the previous color, reloads Nginx, and stops the failed candidate containers.
39. **How does Let's Encrypt HTTP-01 verification work?**
    Certbot writes a challenge token to `/var/www/certbot/.well-known/acme-challenge/` which Let's Encrypt fetches over port 80 before issuing the certificate.
40. **Why should `HSTS` only be on HTTPS responses?**
    Browsers ignore HSTS over plain HTTP and enforcing it on localhost can break local HTTP testing.
41. **What does `no-new-privileges:true` do?**
    Prevents processes inside a container from gaining new privileges via setuid binaries.
42. **Why does `api` use `_.pick(req.body, ['customer', 'item'])`?**
    Whitelists only allowed fields to prevent unexpected property injection.
43. **What does `Content-Security-Policy: default-src 'self'` protect against?**
    Blocks inline scripts and unauthorized external script/network origins even if an XSS bug existed.
44. **What happens if `postgres` stops while `api` is running?**
    `/api/health` returns `503` (`postgres: unhealthy`); when Postgres recovers, `pg.Pool` reconnects and `/api/health` returns `200`.
45. **Why does `Jenkinsfile` use `disableConcurrentBuilds()`?**
    Prevents two pushes from racing to deploy different commits to the same VM.

### Advanced (46–60)

46. **What is the limitation of container rollback with irreversible DB migrations?**
    Destructive SQL (e.g., `DROP COLUMN`) breaks older API code on rollback; schema changes should be backward-compatible (expand-and-contract).
47. **How does `nginx -s reload` avoid dropping active connections?**
    The master process starts new workers with the updated config while old workers finish in-flight requests before exiting.
48. **What is the security risk of mounting `/var/run/docker.sock` in Jenkins?**
    Docker socket access is equivalent to root on the host; never mount it into application containers, and isolate CI runners in production.
49. **Why is Redis `BLMOVE` safe for concurrency?**
    Redis executes commands single-threaded, so popping from `order_events` and pushing to `order_events_processing` happens atomically.
50. **Why use `API_BASE_URL=/api` instead of a full URL?**
    A relative `/api` path lets the exact same frontend image run on `localhost:8080` and `https://domain.com` without rebuilding.
51. **How do you debug a container stuck in `unhealthy`?**
    Inspect `docker inspect --format '{{json .State.Health}}' <container>`, check `docker compose logs`, and run the healthcheck command via `docker exec`.
52. **Why set `proxy_http_version 1.1` and `proxy_set_header Connection ""` in Nginx?**
    Enables persistent `keepalive` connections to `api_upstream` and `frontend_upstream`, reducing TCP handshake overhead.
53. **Difference between `SIGTERM` and `SIGKILL`?**
    `SIGTERM` lets the worker close Redis/Postgres connections cleanly; `SIGKILL` kills the process immediately after Docker's grace period.
54. **What happens if Redis `appendonly yes` is enabled?**
    Redis logs write operations to disk (`redis_data` volume) so queued events survive container restarts.
55. **Why keep `COPY package.json package-lock.json` before `COPY src` in Dockerfiles?**
    Maximizes Docker layer caching so `npm ci` only re-runs when dependencies change, not on every source edit.
56. **How does `smoke-test.sh` verify the full stack?**
    Checks frontend `200`, `/api/health` (`200` + both deps healthy), `/api/version` (exact `COMMIT_SHA` + `GITHUB_USERNAME`), `POST /api/orders` → worker updating status to `preparing`, and SQLi `400` rejection.
57. **Why does `frontend/serve.js` have `resolveSafePath`?**
    Prevents directory traversal (`../../etc/passwd`, `%2e%2e`, null bytes) by verifying the resolved path starts with `rootPath + path.sep`.
58. **How does `nginx/default.conf` preserve upstream error status codes on `50x.html`?**
    `error_page 500 502 503 504 /50x.html;` without `=200` serves the custom HTML page while keeping the original `502`/`503`/`504` status code.
59. **How would you scale Orbit Beacon beyond one VM?**
    Use a cloud load balancer in front of stateless Nginx/Frontend/API instances, managed PostgreSQL (RDS) and Redis (ElastiCache), and multiple worker replicas.
60. **How do you rotate production secrets safely?**
    Update secrets in `.env` / Jenkins credentials and trigger a rolling/blue-green restart; revoke old GitHub tokens immediately.
