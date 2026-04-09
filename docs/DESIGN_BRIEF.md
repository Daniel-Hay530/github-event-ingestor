# Design brief — GitHub Event Ingestor

## Problem

We need a small, reviewable service that **pulls GitHub’s public events feed** (`GET /events`), **keeps only `PushEvent` items**, persists them **durably and idempotently** (safe replays), and exposes **queryable fields** without forcing analysts to parse JSON. The take-home also asked for **Docker Compose**, **PostgreSQL**, **stdout logging**, and **no GitHub token** (anonymous API = strict rate limits).

## Architecture

```
GitHub GET /events (JSON array)
        │
        ▼
GitHub::EventsClient  ──► rate limits, 429 + Retry-After, If-None-Match / ETag / 304
        │
        ▼
GitHub::PushEventsIngestor
        ├── filter type == PushEvent
        ├── PushMetadataExtractor → structured columns + raw JSON (jsonb)
        ├── idempotent insert (unique github_event_id)
        └── GitHub::EnrichmentService → GET actor.url / repo.url (deduped by GitHub id)
        │
        ▼
PostgreSQL (push_events, github_users, github_repositories, github_feed_states)
```

**Entry point:** Rake task `github:ingest_push_events`, runnable locally or via `docker compose run --rm ingest`.

## Tradeoffs

| Choice | Rationale |
|--------|-----------|
| **Polling public events** vs webhooks | Assessment required the public API without auth; webhooks need a registered app and secrets. |
| **Anonymous API** | No token simplifies setup; **cost** is low rate limits (~60/hr unauthenticated per GitHub docs) and no guaranteed ordering beyond “recent”. |
| **Raw + structured columns** | JSONb keeps auditability; extracted columns keep SQL simple for reporting. |
| **Enrichment in-process** | After each ingest batch, resolve `actor`/`repo` URLs once per GitHub id and cache rows; no separate worker/queue to keep the footprint small. |
| **Faraday + WebMock in tests** | Clear HTTP boundary; CI never depends on live GitHub. |

## Rate limits and HTTP behavior

- **Events feed:** `GitHub::EventsClient` reads `X-RateLimit-*`, backs off on **429** using `Retry-After` (bounded retries and max sleep cap). Successful responses log `phase=events_fetch` with `ratelimit_remaining`, `ratelimit_limit`, and `ratelimit_reset` for operators.
- **Enrichment:** Same timeouts and 429 handling via a shared-style `ResourceClient`; **429 after max retries** skips that URL and continues.
- **304 / ETag:** After each **200** response with an `ETag`, the ingestor persists it in **`github_feed_states`** (keyed by the configured feed URL) **only after** push rows for that response are written and best-effort enrichment finishes, so a crash mid-batch cannot advance the cursor and cause a later **304** to skip unprocessed events. The next run sends **`If-None-Match`**; GitHub may respond **304** with an empty body so no events are reprocessed—reducing redundant work under anonymous rate limits. **Continuous scheduling** (cron, systemd timer, etc.) is external; Compose runs one-shot `ingest` by design.

## Durability and idempotency

- **Natural key:** GitHub event `id` (string) → `push_events.github_event_id` with a **unique index**.
- **Inserts:** `insert` + rescue `RecordNotUnique` and in-batch dedupe so repeated runs or overlapping batches do not create duplicates.
- **Failures:** Malformed single events are skipped and counted; invalid **entire** response body fails the run with a logged preview (operators can see corruption without crashing the Ruby process from unrelated bugs in the outer rake rescue).

## Enrichment policy

- Tables keyed by GitHub’s numeric **`github_id`** for users and repositories.
- **If row exists → no HTTP.** Otherwise `GET` the URL from the event payload.
- **404:** log and skip that resource (deleted or inaccessible).
- **Other errors:** log warning/error, continue; ingest **still completes** so one bad URL does not block persistence of push rows.
- **Optional spacing between enrichment GETs** (`GITHUB_ENRICHMENT_MIN_INTERVAL_MS`, default `0`): enforces a minimum interval between successive enrichment requests in a batch so many distinct actor/repo ids do not hit the API in one burst (helps under tight anonymous limits). Sequential processing only—no parallel fan-out.

## Idempotency, growth, and retention

- **Uniqueness:** `push_events.github_event_id`, `github_users.github_id`, `github_repositories.github_id` are protected by unique indexes; ingest uses insert + duplicate handling so replays do not multiply rows.
- **Growth:** tables grow with **distinct** GitHub ids and events seen over time. There is **no TTL, pruning, or partitioning** in this repo—operators would add retention policies or archival if storage became a concern.

## Testing

- **Unit tests** (WebMock, no live GitHub): HTTP client, ingestor, enrichment, metadata extraction, rake exit codes.
- **Integration test** (`test/integration/github_push_events_ingest_integration_test.rb`): one scenario runs `GitHub::PushEventsIngestor` with real Active Record + PostgreSQL (as in `docker compose run --rm test` and CI’s `db:prepare` + `bin/rails test`), with the GitHub API fully stubbed. This validates wiring across `EventsClient` → persistence → `EnrichmentService` without network flakiness.

## What we did **not** build

- **Pagination** of the events feed: each ingest run performs **one** `GET` to the configured events URL and processes that response (GitHub’s public feed returns a single page per request; we do not follow `Link` headers for additional pages).
- **Built-in daemon or Sidekiq loop** for polling: operators schedule `docker compose run --rm ingest` (or `bin/rails github:ingest_push_events`) on an interval; the service stays a small batch job.
- **Webhooks** or HMAC verification.
- **OAuth / PAT** flows (anonymous-only by design).
- **Background jobs** (Sidekiq, etc.) or **Redis** for queues.
- **Admin UI** or REST API for querying events (DB + SQL / `rails runner` only).
- **Retention policies**, partitioning, or archival to object storage.
- **Multi-tenant** or per-org feeds beyond the single public stream.

These are intentional scope boundaries for a time-boxed take-home; the schema and service boundaries could evolve toward webhooks, authenticated higher limits, or async enrichment if product requirements change.
