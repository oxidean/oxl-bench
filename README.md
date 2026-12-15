# oxl-bench

This repository is [`oxidean/oxl-bench`](https://github.com/oxidean/oxl-bench).

Performance tracking and the latest cross-language baseline: [oxidean/oxl#388](https://github.com/oxidean/oxl/issues/388).

Oxl backend benchmark observatory. The Oxl API accepts benchmark runs,
dispatches them through Floci's SNS → SQS, and an Oxl worker executes each
run as an isolated `/usr/bin/time -lp bin/bench-target` process, persisting
runs and metrics in DynamoDB (Floci). The Octane (not React) + Vite SPA
displays triggers, live metric cards, and run history.

## Backend comparison (Oxl vs Rust vs Go)

The same benchmark suite also ships as native Rust (`backend/rust/`, Axum +
in its own 1 vCPU / 2 GiB / 128-PID container with its own isolated Floci
instance, executes matched workloads (`integer-chain`, `allocation-scan`,
`json-roundtrip`, `http-concurrency`, `queue-storage-e2e`) as child processes
measured with `/usr/bin/time`, and persists durable records in its own
DynamoDB table via SNS → SQS with at-least-once reconciliation.

The comparison orchestrator (`benchmark/`, Go) dispatches each case 10 times
per language in rotating order (Oxl->Rust->Go / Rust->Go->Oxl / Go->Oxl->Rust),
optionally after discarded warmup rounds, samples per-container cgroup v2
`cpu.stat` + `memory.peak` deltas (each service container's own cgroup, not the
whole machine), validates cross-language checksum parity, and writes JSONL +
summary files under `.local/comparisons/`. It exposes the browser-facing
control API on port 8090.

`scripts/compare.sh` uses `docker compose` by default; set
`CONTAINER_ENGINE=podman` to route through Podman (the script detects which
runtime owns the containers when it resolves their cgroup paths).
`./scripts/compare.sh report` prints a Markdown
summary (medians, spreads, checksum parity, failures) of the latest comparison.

### Behavior corpus

`backend/corpus.json` is the shared behavior corpus: fixed `(case_id, seed,
size, checksum)` workload vectors plus invalid-request vectors. The Oxl, Go,
and Rust unit tests each consume the same file, so behavior drift in any
language fails its tests immediately. `scripts/corpus.sh verify`
additionally cross-checks every vector against all three built child
binaries, including full-uint64 wrap seeds that exercise mod-2^64
semantics; `scripts/corpus.sh regen` rebuilds the file from the binaries.

The suite also runs on demand in CI: use the `benchmark-comparison` workflow's
"Run workflow" button (case, repetitions, warmup, seed, and runner are
inputs). Shared GitHub runners are noisier than a dedicated machine, so treat
their absolute numbers with care; cross-language parity checks stay valid.

```sh
./scripts/compare.sh up      # start the comparison stack (7 containers)
./scripts/compare.sh run --repetitions 10 --seed 42              # full suite: 150 attempts
./scripts/compare.sh run --case integer-chain --repetitions 1 --warmup 1 --seed 42 # bounded smoke: 3 attempts + warmup
./scripts/compare.sh status && ./scripts/compare.sh down
```

Container counters require cgroup v2 inside the container runtime; the runner
fails before dispatching when they are unavailable. The 2 GiB service limit is
identical for all three languages and exists because the Oxl interpreter's
workload child legitimately peaks near 1 GiB on `integer-chain` (a real
comparison insight: Rust peaks at ~3 MiB and Go at ~40 MiB for the same work).
Backend service containers sit on `internal: true` networks, so they expose no
host ports; reach them through the runner or `compose exec`.

The SPA's Comparison tab drives the orchestrator: one action starts the full
suite, progress polls every 2 s, and the case tables show per-language
container and child metrics, median/min–max spread, checksum agreement, and
missing/failed sample counts. Legacy single-backend runs remain on the other
tabs.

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
- `scripts/compare.sh` — comparison stack lifecycle (`up|run|status|cancel|report|down`).
- `scripts/corpus.sh` — behavior corpus verification/regeneration (`verify|regen`).
- `backend/target.oxl` — benchmark payload (`compute`, `memory`) whose
  mixed integer chain keeps even small runs measurable, plus the parity
  cases (`integer-chain`, `allocation-scan`, `json-roundtrip`) shared with
  the Rust and Go services.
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
