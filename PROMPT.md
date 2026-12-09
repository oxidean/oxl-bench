# PROMPT.md — session state for fullstack-bench

## What this project is

Fullstack benchmark observatory: **oxl** backend + **Octane** (not React) SPA via Vite.
Runs Oxl workloads in isolated processes, measures them, dispatches through Floci's
AWS emulation (SNS → SQS → DynamoDB). Repo: `github.com/oxidean/oxl-fullstack-bench`
(`main` = empty default branch, `init` = current state). Local oxl toolchain build:
`/private/tmp/oxl` (upstream main). Local oxl binary: `/private/tmp/oxl/target/oxl`.

## Migration state: SQLite → DynamoDB via Floci (COMPLETE)

- `backend/main.oxl` stores runs in DynamoDB (`bench-runs` table, base key
  `id`, GSI `list-index` (gsi1pk="runs", created_at) for history, GSI
  `status-index` (status, created_at) for publish/dispatch queues and
  reconciliation). Both API and worker use vendored `extra/aws` clients
  with SigV4 against Floci.
- The API calls DynamoDB in-process for POST/GET/DELETE `/api/runs`.
  Suspendable `http.Handler.route` support in oxl 0.33.x removed the old
  API/worker file inbox + snapshot transport.
- The worker owns SNS publish, SQS receive, benchmark execution and the
  at-least-once reconciler for Floci's silently dropped fan-outs.
- Pipeline stage timestamps (`dispatched_at`, `started_at`, `finished_at`)
  are recorded per status transition and power the UI's pipeline panel.

## RESOLVED: queued runs never reached completed

Fixed in the current build. Root causes, in the order they were found:
1. The reconcile query built a body with a missing closing brace (root
   object never closed) — Floci answered SerializationException. The vals
   object now closes correctly in both branches (with/without cutoff).
2. `update_status` appended a stray `}` — same brace-counting bug class.
   It now builds names/vals as complete objects (braces stay open until
   the end, no substr surgery).
3. `reconcile_stuck` only ran on the empty-receive branch — stale SQS
   messages (for runs deleted by resets) kept that branch from ever
   firing. Reconcile now runs EVERY loop pass.

Verified end-to-end: compute and memory runs both reach `completed` with
pipeline timestamps populated; reset clears everything. Keep the notes
below — they explain the emulator quirks and debugging workflow.

## Latest follow-up: input validation, reset handling, and live data

The API rejects malformed JSON, non-string profiles, non-integer iteration
counts, unsupported profiles, and out-of-range iterations with HTTP 400.
SNS messages accept both raw-delivery bodies and standard SNS envelopes.
The worker's queue creation uses the configured 900-second visibility and
20-second queue receive defaults; each receive explicitly asks for a 1-second
wait because `extra/aws/sqs` cannot yet express `WaitTimeSeconds=0` (#334).

Reset uses bounded `curl -X POST` with the DynamoDB JSON 1.0 `DeleteTable`
target (HTTP DELETE is wrong for this protocol). It checks curl exit status,
HTTP status, and parsed response shape/error code before recreating the table.
`extra/aws` still has no DeleteTable method (#332).

**Local Floci data-loss incident:** while probing DeleteTable against the live
Floci endpoint, I accidentally deleted `bench-runs` and its 22 prior runs.
The API correctly returned 500 while the raw fallback used the wrong HTTP
method; I manually recreated the table schema, fixed the method, and verified
the reset endpoint. A fresh compute run completed with metrics and stage
timestamps; current local history contains that single recovery run. The
previous 22 run records cannot be recovered from the API.
## Architecture (current)

The API talks to DynamoDB IN-PROCESS (oxl 0.33.4 susp route handlers +
extra/aws clients) — the old API↔worker file inbox/snapshot transport is
gone. The worker owns SNS publish, SQS receive, benchmark execution and
the reconciler (re-publishes publish_pending older than 10 s, executes
queued older than 10 s — Floci's SNS→SQS fan-out silently drops messages).
Dispatch latency is bounded by the 10 s reconcile window when the direct
publish stalls (Floci concurrency quirk).

## Observation: idle API process exits silently after a few minutes

The bench-api HTTP server process sometimes exits CLEANLY (no crash report,
no log output) after a few minutes of idle time, while the worker survives.
Suspected oxl runtime behavior: the serve loop's poll machine may be treated
as completed when inner tasks drain. Workaround: restart the pair (or run
`scripts/dev.sh`, which keeps them attached to a long-lived shell). If it
reproduces on stock oxl examples, file an upstream issue with a minimal repro.

## Floci quirks and debugging notes (still relevant)
1. Watch for Floci emulator wedging: worker polls SQS every 0.5 s; Floci (long up)
   intermittently stalls 5 s+ for one client while serving another instantly. A Floci
   container restart clears wedges; DynamoDB data persists (bind-mounted
   `.local/floci-data/`).
2. Crash reports land in `~/Library/Logs/DiagnosticReports/bench-api-*.ips` — the
   earlier segfault (`o_poll_send_pending`, nil-deref on missing `Items` key) was fixed
   with nil guards; if new segfaults appear, parse the .ips (faulting frames name the
   oxl poll machine, e.g. `o_poll_send_pending`).

## Debugging tips that saved time here

- oxl `println` output is lost on segfault/TERM (buffered) — prefer observable state
  (DDB Scan via curl, API responses) over log traces.
- `json.jget` returns nil for missing keys — **nil-check before `.child`/field reads**;
  the segfault class was `items.child` on a missing `"Items"` key.
- DynamoDB JSON bodies built by string concat: count braces carefully — the recurring
  bug class was a missing/stray closing brace (validate a built body with `python3 -c
  "import json;json.loads(open('...').read())"`).
- Floci quirks: SNS→SQS fan-out silently drops messages (mitigated by
  `reconcile_stuck`, at-least-once); killing a client mid-long-poll wedges that queue's
  receive path permanently. The worker requests a one-second wait; `extra/aws/sqs`
  currently omits `WaitTimeSeconds` for zero, so true short polling is not expressible
  when the queue default is long polling (upstream issue #334). Recreating a
  queue/topic under the same name can leave stale state (wipe `.local/floci-data/` +
  `scripts/aws-setup.sh`).
- oxl `for` loops have no C-style init form: `i := 0; for i < n { ... i = i + 1 }`.
- `http.Handler` declares `susp route`; regular implementations may remain
  non-suspending or suspend transitively through network calls.

## Upstream issues filed (oxidean/oxl)

- #298: `std/net/http` custom request headers — closed; verified adopted.
- #299: suspendable HTTP handlers — closed; verified adopted.
- #300: AWS service SDKs (`extra/aws`) — closed; vendored dependency adopted.
- #332: missing DynamoDB `DeleteTable`; reset uses bounded curl.
- #333: `AttrMap` ownership ergonomics feedback.
- #334: `extra/aws/sqs` cannot explicitly request `WaitTimeSeconds=0`.


## Run stack

```sh
podman compose up -d floci          # AWS emulator on 127.0.0.1:4566
./scripts/aws-setup.sh              # SNS topic + SQS queue + subscription
scripts/dev.sh                      # builds backend, starts api+worker+SPA (5173)
# or manually: nohup ./bin/bench-api worker &  nohup ./bin/bench-api &
```

API on :8080 (`/api/health`, `/api/runs` GET/POST/DELETE, `/api/runs/:id`), SPA on
:5173 (proxies /api). Processes die with the tool shell — start detached
(`subprocess.Popen(..., start_new_session=True)`) or via `scripts/dev.sh`.

## Verification snippet

```python
import json, time, urllib.request
def req(m, p, b=None):
    r = urllib.request.Request("http://127.0.0.1:8080" + p, method=m,
        data=json.dumps(b).encode() if b else None, headers={"content-type": "application/json"})
    return json.loads(urllib.request.urlopen(r, timeout=15).read())
run = req("POST", "/api/runs", {"profile": "compute", "iterations": 1000000})
for _ in range(15):
    time.sleep(2)
    d = req("GET", "/api/runs/" + run["id"])
    if d["status"] in ("completed", "failed"): break
print(d["status"], d["result"])
```

Verified behavior: API/worker and UI-triggered runs reach `completed` with
elapsed_ms, throughput, RSS, and pipeline timestamps; Overview shows the
run KPIs and throughput trend.

## Current UI work and verification

The SPA refresh keeps Oxidean-dark/coral/teal styling, all existing metrics,
and Tailwind-only component styling. Overview groups completion/failure KPIs,
throughput, queue health, and latest-run measurements. Run history keeps every
result column and reset action, with improved row and heading contrast.
Insights compares scale and workload profiles. Both charts now provide
per-point hover and keyboard-focus tooltips; throughput tooltips include
iteration count, wall and CPU time, and peak RSS. Scale-chart tooltips include
profile, run time, iterations, wall and CPU time, RSS, and timing quality.

SPA package management and tests use Bun. `web/bun.lock` is the lockfile.
`bun run test` runs unit, API integration, Octane render snapshots, and
Playwright browser workflows. Browser tests build the SPA and serve static
assets from `dist/` through an ephemeral Node HTTP server with deterministic
API fixtures. Desktop, mobile, history, and insights screenshots live in
`web/tests/snapshots/`; refresh them with `UPDATE_SNAPSHOTS=1 bun run
test:browser`, and refresh markup snapshots with `bun run test:render
--update-snapshots`.

The follow-up passed a frozen Bun install, typecheck, 6 unit tests, 3 API
integration tests, 7 Octane render tests with 10 snapshots, 7 browser tests
including pointer and keyboard chart tooltip interactions, and a production
build. Desktop, mobile, history, and insights browser snapshots were updated;
live Chromium verified the overview and insights surface. No commit or push has
been made for this follow-up.
