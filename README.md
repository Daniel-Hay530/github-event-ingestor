# GitHub Event Ingestor

Rails 7 API-only app for ingesting GitHub public events (StrongMind take-home).

## Prerequisites

- Ruby **3.2.2** (see [`.ruby-version`](.ruby-version)) — local use
- **Docker Desktop** — recommended way to run Postgres and the app

## Configuration

### GitHub HTTP client (ingestion)

| Variable | Default | Purpose |
|----------|---------|---------|
| `GITHUB_EVENTS_URL` | `https://api.github.com/events` | Public events feed URL |
| `HTTP_CONNECT_TIMEOUT` | `5` | Faraday connect/open timeout (seconds) |
| `HTTP_READ_TIMEOUT` | `15` | Faraday read timeout (seconds) |
| `GITHUB_HTTP_MAX_RETRIES` | `5` | Max **429** retries before failing |
| `GITHUB_HTTP_USER_AGENT` | `github-event-ingestor` | `User-Agent` sent to GitHub |
| `GITHUB_ENRICHMENT` | `true` | After each ingest, `GET` +actor.url+ and +repo.url+ once per GitHub id and cache JSON in `github_users` / `github_repositories` (skipped if row exists) |

The client honors `Retry-After` on **429** responses (with a minimum wait and a hard cap), parses `X-RateLimit-*` headers into `GitHub::RateLimitInfo`, and supports optional conditional requests via `If-None-Match` / **304** when you reuse a prior `ETag` from `GitHub::EventsClient#fetch`.

### Rails credentials

Rails encrypted credentials require `RAILS_MASTER_KEY`. From the repo root:

```bash
export RAILS_MASTER_KEY="$(cat config/master.key)"
```

Use the same variable in your shell (or a `.env` file loaded by Compose) before `docker compose` commands.

## Docker Compose

**Start Postgres and the API server:**

```bash
export RAILS_MASTER_KEY="$(cat config/master.key)"
docker compose up --build
```

**Run one-off ingestion** (fetches public events, persists `PushEvent` rows into `push_events`):

```bash
export RAILS_MASTER_KEY="$(cat config/master.key)"
docker compose run --rm ingest
```

This runs `bin/rails github:ingest_push_events` after `db:prepare`. Re-running is safe: duplicate GitHub event ids are skipped (unique index on `github_event_id`).

**Run tests / smoke checks:**

```bash
export RAILS_MASTER_KEY="$(cat config/master.key)"
docker compose run --rm test
```

Services:

| Service | Role |
|--------|------|
| `db` | PostgreSQL 16 |
| `web` | Puma on port **3000** |
| `ingest` | One-shot `github:ingest_push_events` (GitHub public events → `push_events`) |
| `test` | `db:prepare`, Zeitwerk check, and **`bin/rails test`** (Minitest + WebMock) |

The app connects via `DATABASE_URL` to the `db` service when using Compose.

## Local development (without Docker)

```bash
bundle install
bin/rails db:prepare
bin/rails server
```

**Ingest once (hits real GitHub API; respect rate limits):**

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

## Verification (expand as features land)

1. **Compose:** `docker compose up --build` — `web` should log Puma listening; `db` should pass healthcheck.
2. **Database:** After `docker compose run --rm ingest` or `web` startup, connect to Postgres and confirm `github_event_ingestor` exists once migrations exist.
3. **Logs:** Use `docker compose logs -f web` for API output.
