# PROMPT.md — session state for fullstack-bench

## What this project is

Fullstack benchmark observatory: **oxl** backend + **Octane** (not React) SPA via Vite.
Runs Oxl workloads in isolated processes, measures them, dispatches through Floci's
AWS emulation (SNS → SQS → DynamoDB). Repo: `github.com/oxidean/oxl-fullstack-bench`
(`main` = empty default branch, `init` = current state). Local oxl toolchain build:
`/private/tmp/oxl` (upstream main). Local oxl binary: `/private/tmp/oxl/target/oxl`.

## Migration state: SQLite → DynamoDB via Floci (COMPLETE)

- `backend/main.oxl` storage layer rewritten to DynamoDB (`bench-runs` table, base key
  `id`, GSI `list-index` (gsi1pk="runs", created_at) for history, GSI `status-index`
  (status, created_at) for publish/dispatch queues + reconciliation). Unsigned requests
  work against Floci (JSON 1.0, `X-Amz-Target: DynamoDB_20120810.*`).
- Pipeline stage timestamps (`dispatched_at`, `started_at`, `finished_at`) recorded per
  status transition — power the UI's pipeline panel.
- Architecture constraint discovered: **a `http.Handler.route` that does network I/O
  becomes transitive-suspendable and cannot satisfy the `http.Handler` interface**
  (interfaces can't declare `susp`; `net.dial_timeout` propagates the mark). Fix:
  API/worker split — the API never touches Floci (file inbox WAL + snapshot read
  model, see the architecture note in README.md).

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

## Architecture (current)

The API talks to DynamoDB IN-PROCESS (oxl 0.33.4 susp route handlers +
extra/aws clients) — the old API↔worker file inbox/snapshot transport is
gone. The worker owns SNS publish, SQS receive, benchmark execution and
the reconciler (re-publishes publish_pending older than 10 s, executes
queued older than 10 s — Floci's SNS→SQS fan-out silently drops messages).
Dispatch latency is bounded by the 10 s reconcile window when the direct
publish stalls (Floci concurrency quirk).

## Upstream issues (filed)

- #298 (susp handlers), #299 (custom headers), #300 (jq on stream) — all
  fixed in 0.33.x; verified and commented on each
- #332 — extra/aws DynamoDB client missing DeleteTable (reset flow uses a
  raw curl call as a workaround)
- #333 — extra/aws AttrMap ownership ergonomics (own-returning constructors
  fight value-param call sites; we build maps by hand in tests)

## Observation: idle API process exits silently after a few minutes

The bench-api HTTP server process sometimes exits CLEANLY (no crash report,
no log output) after a few minutes of idle time, while the worker survives.
Suspected oxl runtime behavior: the serve loop's poll machine may be treated
as completed when inner tasks drain. Workaround: restart the pair (or run
`scripts/dev.sh`, which keeps them attached to a long-lived shell). If it
reproduces on stock oxl examples, it is worth its own upstream issue.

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
  receive path permanently (worker uses short polling, `WaitTimeSeconds=0`); recreating
  a queue/topic under the same name corrupts state (wipe `.local/floci-data/` +
  `scripts/aws-setup.sh`).
- oxl `for` loops have no C-style init form: `i := 0; for i < n { ... i = i + 1 }`.
- oxl interfaces cannot declare `susp` methods; suspendability propagates transitively
  through call edges.

## Upstream issues filed (oxidean/oxl)

- #298 `std/net/http` cannot set custom request headers (blocks DynamoDB JSON 1.0)
- #299 HTTP server handlers cannot perform network I/O (suspend mark + interface)
- #300 proposal: `oxl/extra` AWS SDK package (query/JSON 1.0/REST clients, SigV4)
- Draft texts also in `.local/drafts/`.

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

Expected when the open bug is fixed: `completed` with elapsed_ms/itps/rss and
pipeline timestamps populated; UI (127.0.0.1:5173) Overview shows KPIs + trend.
