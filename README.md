# fullstack-bench

Oxl backend benchmark observatory. The Oxl API accepts benchmark runs,
dispatches them through Floci's SNS → SQS, and an Oxl worker executes each
run as an isolated `/usr/bin/time -lp bin/bench-target` process, persisting
runs and metrics in DynamoDB (Floci). The Octane (not React) + Vite SPA
displays triggers, live metric cards, and run history.

Architecture note: the API process never touches Floci — route handlers that
do network I/O are suspendable and cannot satisfy `http.Handler` on stock
oxl (upstream issues oxidean/oxl #298/#299). The API appends run rows to a
file inbox (`data/runs-inbox.jsonl`) and reads a snapshot the worker
rewrites after every DynamoDB change (`data/runs-snapshot.txt`).
## Layout

- `backend/main.oxl` — API (port 8080) and worker (`./bin/bench-api worker`).
- `backend/target.oxl` — benchmark payload (`compute`, `memory`) whose
  mixed integer chain keeps even small runs measurable.
- `web/` — Octane + Vite SPA styled entirely with Tailwind utilities
  (tokens in `web/src/styles.css` via `@theme`; no custom component CSS).
  Tabbed views: Overview (KPIs, throughput trend, queue health, latest-run
  pipeline), Runs (history table + per-run pipeline detail), Insights
  (scale scatter, profile comparison, reliability diagnostics), plus a
  persistent Benchmark Runner sidebar and a history Reset action.
  `DELETE /api/runs` clears the history (the Reset button calls it).
- `compose.yaml` — Floci (AWS emulator) on `127.0.0.1:4566`, persistent
  state in `.local/floci-data/` (gitignored).
- `scripts/dev.sh` — build + run everything locally.
- `scripts/aws-setup.sh` — idempotent queue/topic/subscription bootstrap.

## Run

```sh
podman compose up -d floci
./scripts/aws-setup.sh
scripts/dev.sh            # builds both binaries, starts api+worker, then the SPA
```

## Verification

```sh
curl -s localhost:8080/api/health
curl -s -X POST -H 'Content-Type: application/json' \
  -d '{"profile":"compute","iterations":1000000}' localhost:8080/api/runs
curl -s localhost:8080/api/runs
```

## Operational notes (Floci)

- **Dispatch is at-least-once.** Floci's internal SNS→SQS fan-out
  occasionally drops messages silently (no API error, nothing in logs). The
  worker's `reconcile_stuck` sweep picks up any run still
  `publish_pending`/`queued` after ~10 s and executes it directly, so runs
  complete regardless; `process_run` re-checks run status, so a duplicate
  delivery is a no-op.
- **Never abort an in-flight `ReceiveMessage` long-poll** (e.g. by killing a
  client mid-wait): it wedges that queue's receive path permanently —
  `ReceiveMessage` then returns empty while the store still holds messages.
  The worker therefore uses short polling (`WaitTimeSeconds=0`).
- **Deleting and recreating a queue/topic under the same name leaves stale
  internal state** — fresh names behave, the reused names do not. If the
  pipeline wedges, wipe `.local/floci-data/` and re-run
  `scripts/aws-setup.sh` (stop the container first).
- **`CreateQueue` with attributes differing from the existing queue fails
  with 400** (AWS-compatible). The worker falls back to `GetQueueUrl`;
  `scripts/aws-setup.sh` creates the queue with the same attributes.
- The API/worker split (file inbox + snapshot) exists because route
  handlers cannot do network I/O on stock oxl — see issues #298/#299. Once
  upstream supports suspendable handlers or custom headers, `ddb()` can
  call DynamoDB in-process and the split can shrink.
- Measurements run through `/usr/bin/time` with 10 ms resolution; runs of
  ~100k iterations or fewer report `0 ms` / `0 it/s`. The default 1M-iteration
  profiles measure cleanly.
- **Tailwind scans only what `@source` lists.** The oxide scanner does not
  recurse into `.tsrx` files from directory auto-detection, so `styles.css`
  registers explicit sources (`./App.tsrx`, `./components/**/*.tsrx`, …).
  When a Tailwind class silently does nothing, check that its file is
  covered by a `@source` entry and restart `pnpm run dev`.
