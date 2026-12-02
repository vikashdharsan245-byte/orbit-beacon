# Spider DevOps Audit – Level 0

## 1. Overview

As part of Spider DevOps Level 0, I audited the Orbit Beacon application to understand its architecture, identify potential security and reliability issues, and document the risks along with their remediation strategies.

Instead of immediately modifying the code, I first explored the repository, inspected its Git history, followed the application flow, and examined the API, frontend, worker, database, and configuration files.

My objective was to understand how the application works, identify what could go wrong, and determine how those problems should be fixed.

## 2. How I Investigated the Repository

### Step 1: Understanding the project structure

I started by exploring the repository and reading the available documentation.

I inspected:
- `README.md` – to understand the application architecture and setup.
- `TASK.md` – to understand the Level 0 requirements.
- `services/api/` – to inspect API routes, configuration, database operations, and Redis integration.
- `services/frontend/` – to understand how the frontend communicates with the backend and renders data.
- `services/worker/` – to understand background order processing.
- `services/api/migrations/` – to inspect database schema changes and seed data.

This helped me understand the application's basic workflow:

1. The frontend sends an order request to the API.
2. The API stores the order in PostgreSQL.
3. The API publishes an event to Redis.
4. The worker consumes the event.
5. The worker updates the order status in PostgreSQL.

### Step 2: Checking Git tracking and environment files

I wanted to verify whether environment files were properly excluded from Git.

I used:

```bash
git ls-files | grep -E '(^|/)\.env($|\.)'
```

The output showed:

```text
services/api/.env.production
```

This indicated that the production environment file was tracked by Git.

I then checked whether Git was ignoring the file:

```bash
git check-ignore -v services/api/.env.production
```

There was no output, indicating that the file was not being ignored.

Next, I checked the Git history:

```bash
git log --oneline --all -- services/api/.env.production
```

The output showed:

```text
753b60b first commit
```

This confirmed that the environment file had been included in the first commit.

Finally, I inspected its Git index entry:

```bash
git ls-files -s services/api/.env.production
```

The output showed that Git was tracking the file.

**What I discovered:**

The production environment file was committed to the repository. It contained sensitive configuration values, including a database password and a GitHub token.

**How this should be fixed:**

- Add `.env` files to `.gitignore`.
- Remove the tracked environment file from Git using `git rm --cached`.
- Keep production credentials in environment variables or a secure secrets manager.
- Rotate the exposed database password and revoke the exposed GitHub token.
- Remember that removing a file from the latest commit does not remove it from earlier Git history.

### Step 3: Inspecting backend configuration

I inspected the API configuration and database connection files.

Files examined:

```text
services/api/src/config.js
services/api/src/db.js
services/api/src/index.js
services/worker/src/index.js
```

I found that sensitive configuration values were hardcoded in the source code.

**Risk identified:** Credentials stored directly in source files can be exposed to anyone who can access the repository.

**How this should be fixed:**

- Move credentials into environment variables.
- Validate required configuration during application startup.
- Avoid committing secrets to Git.
- Use separate configuration for development and production.

### Step 4: Inspecting API security

I examined the API routes and how they handled user input.

In the order-filtering logic, I found that the status query parameter was directly concatenated into an SQL query.

**Risk identified:** SQL injection.

**How this should be fixed:**

- Use parameterized SQL queries.
- Validate status values against an allowlist.
- Reject unexpected input before executing database queries.

I also noticed that the API used unrestricted CORS configuration.

**Risk identified:** Untrusted websites could potentially make cross-origin requests to the API.

**How this should be fixed:**

- Configure CORS with explicitly allowed frontend origins.
- Avoid unrestricted CORS in production.

### Step 5: Inspecting frontend rendering

I inspected:

```text
services/frontend/src/app.js
```

I found that API-provided values were rendered using `innerHTML`.

**Risk identified:** If untrusted values are inserted into HTML, an attacker may be able to inject malicious markup or JavaScript.

**How this should be fixed:**

- Use `textContent` for displaying ordinary text.
- Avoid inserting untrusted input directly into HTML.
- Sanitize data if HTML rendering is genuinely required.

I also found that the frontend API URL was hardcoded to:

```javascript
const API = 'http://localhost:3000/api';
```

**Risk identified:** The frontend is tied to a local development environment.

**How this should be fixed:**

- Configure the API base URL through environment-specific build configuration.
- Use the correct API endpoint for development and production.

### Step 6: Inspecting the background worker

I inspected:

```text
services/worker/src/index.js
services/worker/src/process.js
```

I found that the worker maintained an in-memory history array and allocated a 256 KB buffer for each processed event.

**Risk identified:** Continuous processing could cause unbounded memory consumption.

**How this should be fixed:**

- Remove unnecessary buffer allocations.
- Avoid storing unlimited event history in memory.
- Use bounded queues or a controlled retention strategy.

I also examined the Redis event-processing flow. The worker uses `BRPOP`, which removes an event from the Redis list before processing it.

**Risk identified:** If the worker crashes after removing an event but before completing processing, that event may be lost.

**How this should be fixed:**

- Use a reliable message-processing pattern.
- Acknowledge events only after successful processing.
- Implement retries and a dead-letter mechanism for repeatedly failing events.

### Step 7: Inspecting database migrations

I examined:

```text
services/api/src/migrate.js
services/api/migrations/
```

I found that the migration script executes SQL files without maintaining a migration history.

The seed migration also inserts sample orders.

**Risk identified:** Running migrations repeatedly could execute the same SQL statements again and insert duplicate sample data.

**How this should be fixed:**

- Maintain a migration tracking table.
- Execute each migration only once.
- Make seed operations safe to repeat where appropriate.

### Step 8: Inspecting the frontend static file server

I inspected:

```text
services/frontend/serve.js
```

I identified a potential path traversal issue because requested paths were joined with the static document root without a proper boundary check.

**Risk identified:** A specially crafted request could potentially access files outside the intended static directory.

**How this should be fixed:**

- Normalize and resolve requested paths.
- Verify that the resolved path remains inside the static document root.
- Reject requests that escape the allowed directory.

### Step 9: Inspecting validation, errors, and health checks

I examined the API validation and error-handling logic.

I identified the following concerns:

- Input validation did not sufficiently restrict field lengths and data types.
- Some API errors exposed internal error messages and stack traces.
- The health endpoint returned success without checking whether PostgreSQL and Redis were available.

**How these should be fixed:**

- Validate request fields, types, lengths, and allowed values.
- Return generic error messages to clients while keeping detailed errors in server-side logs.
- Add dependency checks to the health endpoint.

### Step 10: Reviewing worker reliability and tests

I inspected the worker retry logic and the existing test files.

I identified that the worker did not implement an appropriate retry backoff strategy.

I also found a mismatch in the ETA test:

- `estimateEta(2)` could return a value between 14 and 17.
- The test expected the maximum value to be 16.

**How these should be fixed:**

- Implement retry backoff and a dead-letter strategy.
- Make tests account for the full valid output range.
- Add integration tests for API, database, Redis, and worker interactions.
- Add security tests for SQL injection, XSS, and path traversal.

## 3. Git Investigation Summary

I also compared the initial commit with the latest commit to understand what had changed.

Commands used:

```bash
git status
git log --oneline --all
git diff --stat 753b60b ae7f404
```

The comparison showed that the two commits differed only in `README.md`.

This helped me distinguish between changes already present in the repository and issues that still needed remediation.

## 4. Risk Assessment

| ID | Risk identified | Severity | Recommended remediation |
|---|---|---|---|
| R01 | Production `.env` file tracked in Git | High | Remove from tracking, ignore environment files, rotate exposed secrets |
| R02 | Hardcoded credentials in configuration | High | Use environment variables or a secrets manager |
| R03 | SQL injection in order filtering | High | Use parameterized queries and input allowlists |
| R04 | Unsafe frontend `innerHTML` rendering | High | Use `textContent` or safe sanitization |
| R05 | Unbounded worker memory allocation | High | Remove unnecessary allocations and bound memory usage |
| R06 | Sensitive configuration printed in logs | High | Redact secrets from logs |
| R07 | Internal errors and stack traces exposed | High | Return generic client errors and log details internally |
| R08 | Migrations execute repeatedly | Medium | Add migration tracking |
| R09 | Frontend API URL hardcoded to localhost | Medium | Use environment-specific configuration |
| R10 | Potential path traversal in static server | High | Validate resolved paths against the document root |
| R11 | Unrestricted CORS | Medium | Allow only trusted origins |
| R12 | Health endpoint does not check dependencies | Medium | Check PostgreSQL and Redis connectivity |
| R13 | Worker lacks retry backoff and reliable acknowledgement | Medium | Implement retries, acknowledgement, and dead-letter handling |
| R14 | Incomplete request validation | Medium | Validate types, lengths, and allowed values |
| R15 | Insufficient integration and security tests | Medium | Add integration and security test coverage |
| R16 | ETA test has an incorrect upper bound | Low | Update the expected range to include 17 |

## 5. Conclusion

Through this audit, I learned how to investigate an unfamiliar application systematically instead of relying only on its documentation.

I used Git commands to investigate tracked files and commit history, followed the application flow across the frontend, API, database, Redis, and worker, and inspected the implementation to identify security, reliability, and maintainability risks.

The most important discovery was that the production environment file was