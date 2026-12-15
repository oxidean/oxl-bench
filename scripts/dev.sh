#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$ROOT"
mkdir -p bin data

case "${1:-dev}" in
  dev)
    if ! curl -fsS http://127.0.0.1:4566/_floci/health >/dev/null 2>&1; then
      podman compose up -d floci
      until curl -fsS http://127.0.0.1:4566/_floci/health >/dev/null; do sleep 1; done
    fi
    oxl build backend/target.oxl -o bin/bench-target
    oxl build backend/main.oxl -o bin/bench-api
    ./scripts/dev-worker.sh >data/worker-supervisor.log 2>&1 &
    WORKER_PID=$!
    ./bin/bench-api >data/api.log 2>&1 &
    API_PID=$!
    cleanup() {
      kill "$API_PID" "$WORKER_PID" 2>/dev/null || true
      wait "$API_PID" "$WORKER_PID" 2>/dev/null || true
    }
    trap cleanup EXIT INT TERM
    until curl -fsS http://127.0.0.1:8080/api/health >/dev/null; do sleep 1; done
    cd web
    bun run dev --host 127.0.0.1
    ;;
  down)
    podman compose down
    ;;
  build)
    oxl build backend/target.oxl -o bin/bench-target
    oxl build backend/main.oxl -o bin/bench-api
    ;;
  *)
    echo "usage: $0 [dev|down|build]" >&2
    exit 2
    ;;
esac
