#!/bin/sh
# dev-worker.sh — local stand-in for the container entrypoint's worker
# supervision: restart the worker in place whenever it exits cleanly
# (pass-budget recycle, exit 0). A non-zero exit is a real failure —
# stop and surface it.
set -u
cd "$(dirname "$0")/.."
worker_pid=""
stop_worker() {
  if [ -n "$worker_pid" ]; then
    kill "$worker_pid" 2>/dev/null || true
    wait "$worker_pid" 2>/dev/null || true
  fi
  exit 0
}
trap stop_worker INT TERM HUP
while :; do
  ./bin/bench-api worker >> data/worker.log 2>&1 &
  worker_pid=$!
  wait "$worker_pid"
  status=$?
  worker_pid=""
  if [ "$status" -ne 0 ]; then
    echo "dev-worker: worker exited with status $status; stopping" >&2
    exit "$status"
  fi
  echo "dev-worker: worker recycled cleanly; restarting" >&2
done
