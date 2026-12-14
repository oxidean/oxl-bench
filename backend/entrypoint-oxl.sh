#!/bin/bash
# PID-1 supervisor for the Oxl comparison container.
#
# Starts the worker (queue consumer) and the API in one container,
# records the worker pid for the health probe, and mirrors either
# child's death: if one process exits, the sibling is terminated and
# the container exits non-zero so compose's on-failure restart brings
# the whole pair back together.
set -u

READY_FILE="${WORKER_READY_FILE:-/tmp/worker.ready}"
PID_FILE="${WORKER_PID_FILE:-/tmp/worker.pid}"
WORKER_LOG="${WORKER_LOG:-/tmp/worker.log}"

rm -f "$READY_FILE" "$PID_FILE"
start_worker() {
  rm -f "$READY_FILE" "$PID_FILE"
  /bench-oxl worker >"$WORKER_LOG" 2>&1 &
  worker_pid=$!
  echo "$worker_pid" > "$PID_FILE"
  for _ in $(seq 1 120); do
    if ! kill -0 "$worker_pid" 2>/dev/null; then return 1; fi
    [ -f "$READY_FILE" ] && return 0
    sleep 0.5
  done
  return 1
}

start_worker || {
  echo "entrypoint: worker exited during startup; log:" >&2
  cat "$WORKER_LOG" >&2 || true
  fail
}

api_pid=""
fail() {
  # terminate the sibling so no orphaned child outlives the pair
  if [ -n "$api_pid" ] && kill -0 "$api_pid" 2>/dev/null; then kill -9 "$api_pid" 2>/dev/null || true; fi
  if kill -0 "$worker_pid" 2>/dev/null; then kill -9 "$worker_pid" 2>/dev/null || true; fi
  wait "$worker_pid" 2>/dev/null || true
  [ -n "$api_pid" ] && wait "$api_pid" 2>/dev/null || true
  exit 1
}


/bench-oxl &
api_pid=$!

# relay SIGTERM/SIGINT to both children, then exit
trap 'kill -TERM "$worker_pid" "$api_pid" 2>/dev/null; wait; exit 0' TERM INT

# mirror child death — but a worker that exits 0 recycled itself (pass
# budget): restart it in place, keeping the container, API, and cgroup
# identity intact so the runner's cpu.stat/memory counters stay
# monotonic. Any non-zero worker exit still tears the pair down.
while :; do
  if ! kill -0 "$worker_pid" 2>/dev/null; then
    wait "$worker_pid" 2>/dev/null
    worker_status=$?
    if [ "$worker_status" -eq 0 ]; then
      echo "entrypoint: worker recycled cleanly; restarting in place" >&2
      start_worker || fail
      continue
    fi
    echo "entrypoint: worker exited (status $worker_status)" >&2
    tail -n 50 "$WORKER_LOG" >&2 || true
    fail
  fi
  if ! kill -0 "$api_pid" 2>/dev/null; then
    echo "entrypoint: api exited" >&2
    fail
  fi
  sleep 1
done
