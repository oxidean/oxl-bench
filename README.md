# fullstack-bench

Oxl backend benchmark observatory. The Oxl API accepts benchmark runs,
dispatches them through Floci's SNS → SQS, and an Oxl worker executes each
run as an isolated `/usr/bin/time -lp bin/bench-target` process, persisting
runs and metrics in DynamoDB (Floci). The Octane (not React) + Vite SPA
displays triggers, live metric cards, and run history.

The API and worker use the vendored `extra/aws` clients for DynamoDB access
against Floci, except the reset's `DeleteTable` call: that operation is not
yet in the SDK, so reset uses a bounded raw curl request and validates its
response. The API handles run creation, history, detail reads and reset
in-process; the worker owns SNS publishing, SQS consumption, benchmark
execution, and reconciliation for Floci's occasionally dropped SNS→SQS
fan-out. Suspended API handlers keep slow AWS calls from blocking the server.
## Layout

- `backend/main.oxl` — API (port 8080) and worker (`./bin/bench-api worker`).
- `backend/target.oxl` — benchmark payload (`compute`, `memory`) whose
  mixed integer chain keeps even small runs measurable.
- `web/` — Octane + Vite SPA styled entirely with Tailwind utilities
  (tokens in `web/src/styles.css` via `@theme`; no custom component CSS).
  Tabbed views: Overview (KPIs, throughput trend, queue health, latest-run
  measurements), Runs (high-contrast result table + per-run pipeline detail),
  Insights (scaling chart with hover/focus metric tooltips, profile comparison,
  and queue diagnostics), plus a persistent Benchmark Runner and history reset.
  `DELETE /api/runs` clears the history (the Reset button calls it).
- `compose.yaml` — Floci (AWS emulator) on `127.0.0.1:4566`, persistent
  state in `.local/floci-data/` (gitignored).
- `scripts/dev.sh` — build + run everything locally.
- `scripts/aws-setup.sh` — idempotent queue/topic/subscription bootstrap.

## Run

```sh
podman compose up -d floci
./scripts/aws-setup.sh
scripts/dev.sh            # builds backend, starts api+worker+SPA (Bun/Vite)
```

SPA component and API tests use Bun's runner. `bun run test` also builds the
production SPA, captures Octane render snapshots, and drives the browser UI
against deterministic backend fixtures with desktop and mobile screenshots.

## Verification

```sh
curl -s localhost:8080/api/health
curl -s -X POST -H 'Content-Type: application/json' \
  -d '{"profile":"compute","iterations":1000000}' localhost:8080/api/runs
curl -s localhost:8080/api/runs
```

Run the SPA's full check set separately:

```sh
cd web
bun install --frozen-lockfile
bun run typecheck
bun run test
```

## Operational notes (Floci)

- **Dispatch is at-least-once.** Floci's internal SNS→SQS fan-out
  occasionally drops messages silently (no API error, nothing in logs). The
  worker's `reconcile_stuck` sweep picks up any run still
  `publish_pending`/`queued` after ~10 s and executes it directly, so runs
  complete regardless; `process_run` re-checks run status, so a duplicate
  delivery is a no-op.
- Never abort an in-flight SQS long poll; Floci can wedge that queue's receive
  path if the client is killed mid-wait. The worker explicitly uses a
  one-second receive wait, overriding the queue's 20-second default, then
  checks reconciliation before polling again.
- **Deleting and recreating a queue/topic under the same name leaves stale
  internal state** — fresh names behave, the reused names do not. If the
  pipeline wedges, wipe `.local/floci-data/` and re-run
  `scripts/aws-setup.sh` (stop the container first).
- Worker bootstrap uses the same visibility/receive settings as
  `scripts/aws-setup.sh`; existing queues must match those attributes.
- API and worker both use DynamoDB directly through `extra/aws`; the earlier
  file inbox/snapshot workaround was removed after suspendable handlers landed
  upstream (oxl 0.33.x; issues #298/#299).
- `DELETE /api/runs` uses a bounded raw curl `DeleteTable` call because the
  DynamoDB SDK operation is missing (#332). It validates HTTP status and
  response body before reporting success.
- Measurements use `/usr/bin/time` with 10 ms resolution; runs below that
  threshold are marked low-resolution instead of displaying false precision.
- **Tailwind scans only what `@source` lists.** The oxide scanner does not
  recurse into `.tsrx` files from directory auto-detection, so `styles.css`
  registers explicit sources (`./App.tsrx`, `./components/**/*.tsrx`, …).
  When a Tailwind class silently does nothing, check that its file is covered
  by an `@source` entry and restart `bun run dev` from `web/`.
