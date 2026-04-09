# GitHub Event Ingestor

Rails 7 API-only app for ingesting GitHub public events (StrongMind take-home).

**Design:** see [docs/DESIGN_BRIEF.md](docs/DESIGN_BRIEF.md) (architecture, tradeoffs, rate limits, durability, enrichment, and **out-of-scope** items).

**Assessment alignment:** Rails **API-only** app, **PostgreSQL**, **Docker Compose** (`db`, `web`, **`ingest`**, **`test`**), **no GitHub token** (anonymous `https://api.github.com/events`), **stdout-oriented logs** for Compose (`RAILS_LOG_TO_STDOUT` on `web` / `ingest`). Run the three commands from [How to verify](#how-to-verify-clean-checkout).

## Prerequisites

- Ruby **3.2.2** (see [`.ruby-version`](.ruby-version)) — local use
- **Docker Desktop** — recommended way to run Postgres and the app

Optional: copy [`.env.example`](.env.example) to `.env` if you want to document overrides (Compose sets `DATABASE_URL` itself for the default flow).

## Configuration

### GitHub HTTP client (ingestion)

| Variable | Default | Purpose |
|----------|---------|---------|
| `GITHUB_EVENTS_URL` | `https://api.github.com/events` | Public events feed URL |
| `HTTP_CONNECT_TIMEOUT` | `5` | Faraday connect/open timeout (seconds) |
| `HTTP_READ_TIMEOUT` | `15` | Faraday read timeout (seconds) |
| `GITHUB_HTTP_MAX_RETRIES` | `5` | Max **429** retries before failing |
| `GITHUB_HTTP_USER_AGENT` | `github-event-ingestor` | `User-Agent` sent to GitHub |
| `GITHUB_ENRICHMENT` | `true` | After each ingest, `GET` actor/repo URLs once per GitHub id and cache JSON in `github_users` / `github_repositories` (skipped if row exists) |
| `GITHUB_ENRICHMENT_MIN_INTERVAL_MS` | `0` | Minimum **spacing between enrichment HTTP GETs** (milliseconds). Use a small value (e.g. `50`–`200`) to reduce burst traffic against anonymous rate limits; `0` disables spacing. |
| `RAILS_LOG_TO_STDOUT` | (unset) | Set to `true` in development to send **Rails logs to stdout** (Docker Compose sets this for `web` and `ingest`). |
| `DATABASE_URL` | from `config/database.yml` | **Compose** injects this for each service; override for custom Postgres. |

Each **`github:ingest_push_events`** run performs **one** `GET` to `GITHUB_EVENTS_URL` (plus enrichment `GET`s for uncached actor/repo ids). **429** handling and retry ceilings are controlled by **`GITHUB_HTTP_MAX_RETRIES`** (not separate “poll” loops).

The client honors `Retry-After` on **429** responses (with a minimum wait and a hard cap), parses `X-RateLimit-*` headers into `GitHub::RateLimitInfo`, and supports optional conditional requests via `If-None-Match` / **304** when you reuse a prior `ETag` from `GitHub::EventsClient#fetch`.

### Rails credentials (production only)

Development and test do **not** require `RAILS_MASTER_KEY`. For production deployments that use encrypted credentials, set `RAILS_MASTER_KEY` (or use `config/credentials/production.key`) per standard Rails docs.

## Docker Compose

Assessment commands: **`docker compose up --build`**, **`docker compose run --rm ingest`**, **`docker compose run --rm test`**. Services **`ingest`** and **`test`** match those flows.

### Start Postgres and the API server

```bash
docker compose up --build
```

Expect `db` healthcheck to pass, then `web` logs Puma binding to **0.0.0.0:3000**.

### Run one-off ingestion

```bash
docker compose run --rm ingest
```

Runs `db:prepare` then `bin/rails github:ingest_push_events`. Re-running is safe: duplicate GitHub event ids are skipped (unique index on `github_event_id`).

### Run tests

```bash
docker compose run --rm test
```

Runs `db:prepare`, Zeitwerk check, and **`bin/rails test`** (Minitest + WebMock).

| Service | Role |
|--------|------|
| `db` | PostgreSQL 16 |
| `web` | Puma on port **3000** |
| `ingest` | One-shot `github:ingest_push_events` (GitHub public events → `push_events`) |
| `test` | Automated test suite |

The app connects via `DATABASE_URL` to the `db` service when using Compose. **`web`** and **`ingest`** set **`RAILS_LOG_TO_STDOUT=true`** so Rails and `[github.ingest]` lines show up in `docker compose logs` and in the terminal for `docker compose run`.

### Scheduled / unattended ingestion

The **`ingest`** service runs **one batch** per invocation (fetch → persist → enrich → exit). For unattended operation, schedule the same command your reviewer uses, for example every 10 minutes from the repo root:

```bash
*/10 * * * * cd /path/to/github-event-ingestor && docker compose run --rm ingest >> /tmp/github-ingest.log 2>&1
```

Adjust the interval to balance freshness against GitHub’s anonymous rate limits. The app persists the last **`ETag`** for `GITHUB_EVENTS_URL` in **`github_feed_states`**, so when the feed is unchanged GitHub can respond **304** and the run skips re-fetching the JSON body.

## How to verify (clean checkout)

Use **only** the README and a checkout of this repo.

1. **`docker compose up --build`**  
   - Wait until Postgres is healthy and `web` shows Puma listening on port 3000.  
   - Optional: **`curl -sf http://localhost:3000/up`** should return **`OK`** (Rails health check).  
   - **Time to first API process:** typically **under a minute** on first build (image build + `bundle` + boot), faster on repeat runs.

2. **`docker compose run --rm ingest`**  
   - **Time to first data:** usually **a few seconds** after migrations, depending on GitHub latency and rate limits.  
   - **Expected logs (stdout):** lines tagged `[github.ingest]` — at minimum `phase=start`, then after a successful HTTP response to the events URL **`phase=events_fetch`** with `ratelimit_remaining`, `ratelimit_limit`, and `ratelimit_reset` (from GitHub’s `X-RateLimit-*` headers when present), then either `phase=not_modified` (304 path) or processing, then **`phase=summary`** with `duration_ms`, `fetched`, `push_events`, `inserted`, `skipped_duplicate`, `skipped_invalid`, `success=true/false`.  
   - If the events response is not valid JSON, you may see `[github.events] invalid_events_json` with a short `body_preview`, then a failed summary with `success=false`.

3. **`docker compose run --rm test`**  
   - Should exit **0** and print Minitest results (no network calls to GitHub in CI; WebMock stubs).  
   - Includes unit tests plus an **integration** example (`test/integration/`) that runs the full ingest + enrichment path against PostgreSQL with HTTP stubbed—same stack as CI’s Postgres job.

4. **Database checks** (optional; from the host with Compose running):  
   ```bash
   docker compose exec db psql -U postgres -d github_event_ingestor -c \
     "SELECT github_event_id, repository_full_name, head_sha FROM push_events ORDER BY created_at DESC LIMIT 5;"
   ```  
   **ETag state** (after at least one **200** response with an `ETag` header):  
   `docker compose exec db psql -U postgres -d github_event_ingestor -c "SELECT feed_url, left(etag, 40) AS etag_prefix, updated_at FROM github_feed_states;"`  
   After enrichment:  
   `docker compose exec db psql -U postgres -d github_event_ingestor -c "SELECT login, github_id FROM github_users LIMIT 5;"`  
   and the same for `github_repositories` with `SELECT full_name, github_id ...`.  
   - If no `PushEvent` appeared in the public feed during your window, `push_events` may be empty — re-run ingest later or point `GITHUB_EVENTS_URL` at a stub for demos.

**CI (GitHub Actions):** the **test** job runs `db:prepare`, Zeitwerk check, and `bin/rails test` against Postgres—same assertions as `docker compose run --rm test`, without Docker.

## Local development (without Docker)

```bash
bundle install
bin/rails db:prepare
bin/rails server
```

**Ingest once** (hits the real GitHub API; respect rate limits):

```bash
bin/rails github:ingest_push_events
```

Requires a local PostgreSQL instance and matching `config/database.yml` settings (or `DATABASE_URL`).

### Push event data model (`push_events`)

Each row is one GitHub public **PushEvent** from the feed. **`raw_payload`** keeps the full JSON for audit. Structured columns are filled from that JSON so you can query without unpacking `jsonb`:

| Column | Source (GitHub) | Notes |
|--------|-----------------|--------|
| `github_event_id` | Event `id` | Unique feed event id (string). |
| `github_repository_id` | `repo.id` | Numeric repository id (stable; use for joins). |
| `repository_full_name` | Derived from `repo.url` | `owner/repo` when the URL matches `…/repos/owner/repo`. |
| `github_push_id` | `payload.push_id` | GitHub’s id for the push. |
| `git_ref` | `payload.ref` | e.g. `refs/heads/main`. |
| `head_sha` | `payload.head` | New tip commit. |
| `before_sha` | `payload.before` | Previous tip (may be all zeros for new branches). |

If `repo` or `payload` is missing or partial, structured fields may be null; **`raw_payload`** remains authoritative.

### Enrichment (`github_users`, `github_repositories`)

After push events are processed, **`GitHub::EnrichmentService`** loads full user and repository JSON from the `actor.url` and `repo.url` links in each PushEvent (same HTTP timeouts and 429 backoff as the events feed). Rows are keyed by GitHub’s numeric **`github_id`**; if a row already exists, **no HTTP request** is made for that id.

**Partial success:** **404** on a resource URL → log warning, skip that actor/repo. **429** after max retries on a given request → log error, skip that fetch, ingest still completes. Other HTTP or JSON errors → log warning, continue.

Inspect: `SELECT * FROM github_users LIMIT 5;` and `SELECT * FROM github_repositories LIMIT 5;`

Set `GITHUB_ENRICHMENT=false` to disable enrichment (e.g. tests or offline work).

## Scaffold command used

```bash
rails new . --api --database=postgresql --skip-test --skip-action-mailer \
  --skip-action-mailbox --skip-action-text --skip-active-storage \
  --skip-action-cable --skip-spring --skip-git --force
```

Alterations from the prompt:

- **`--skip-git`** — repository was already initialized; avoids nested `.git`.
- **`--force`** — required so `rails new .` can generate into a non-empty directory (only `.git` existed).

Docker:

- **[`Dockerfile`](Dockerfile)** — default Rails production-oriented image (e.g. Kamal).
- **[`Dockerfile.compose`](Dockerfile.compose)** — development image used by **`docker-compose.yml`** (dev gems, bind mounts).
