# GitHub Event Ingestor

Rails 7 API-only app for ingesting GitHub public events (StrongMind take-home).

## Prerequisites

- Ruby **3.2.2** (see [`.ruby-version`](.ruby-version)) — local use
- **Docker Desktop** — recommended way to run Postgres and the app

## Configuration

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

**Run one-off ingestion job (placeholder until ingestion is implemented):**

```bash
export RAILS_MASTER_KEY="$(cat config/master.key)"
docker compose run --rm ingest
```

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
| `ingest` | One-shot ingestion command (to be wired to GitHub) |
| `test` | `db:prepare`, Zeitwerk check, and a boot smoke run |

The app connects via `DATABASE_URL` to the `db` service when using Compose.

## Local development (without Docker)

```bash
bundle install
bin/rails db:prepare
bin/rails server
```

Requires a local PostgreSQL instance and matching `config/database.yml` settings.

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
2. **Database:** After `docker compose run --rm ingest` or `web` startup, connect to Postgres and confirm `github_event_ingestor_development` exists once migrations exist.
3. **Logs:** Use `docker compose logs -f web` for API output.
