#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$ROOT"
ENGINE=${CONTAINER_ENGINE:-docker}
usage(){ echo "usage: $0 up|run|status|cancel|report|down [--case CASE --repetitions 1..10 --warmup 0..10 --seed N]" >&2; exit 2; }
compose(){ "$ENGINE" compose --profile comparison "$@"; }
service_id(){
  id=$(compose ps -q "$1" 2>/dev/null | head -1)
  [ -n "$id" ] || { echo "container for $1 not running; run '$0 up' first" >&2; exit 1; }
  echo "$id"
}
# cgroup_root prints the per-container cgroup v2 path (relative to /sys/fs/cgroup)
# for a backend service container, so the runner can attribute cpu.stat and
# memory.peak deltas to that container instead of the whole machine.
cgroup_root(){
  id=$(service_id "$1")
  # the compose provider may talk to either runtime: pick the cgroup template
  # by checking which runtime actually owns the container
  if podman ps -q --no-trunc --filter "id=$id" 2>/dev/null | grep -q .; then
    echo "machine.slice/libpod-$id.scope/container"
  else
    echo "system.slice/docker-$id.scope"
  fi
}
command=${1:-}; [ -n "$command" ] || usage; shift
write_roots_env(){
  mkdir -p .local/comparisons
  {
    echo "COMPARISON_CGROUP_ROOT_OXL=/sys/fs/cgroup/$(cgroup_root bench-oxl)"
    echo "COMPARISON_CGROUP_ROOT_RUST=/sys/fs/cgroup/$(cgroup_root bench-rust)"
    echo "COMPARISON_CGROUP_ROOT_GO=/sys/fs/cgroup/$(cgroup_root bench-go)"
    echo "COMPARISON_CODE_REVISION=$(git rev-parse HEAD 2>/dev/null || echo unknown)"
  } > .local/comparisons/cgroup-roots.env
}
case "$command" in
  up)
    compose up -d floci-oxl floci-rust floci-go bench-oxl bench-rust bench-go comparison-runner
    write_roots_env
    ;;
  run)
    case_id=""; repetitions=10; warmup=1; seed=42; run_args=""
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --case) [ "$#" -ge 2 ] || usage; case "$2" in integer-chain|allocation-scan|json-roundtrip|http-concurrency|queue-storage-e2e) case_id=$2 ;; *) usage ;; esac; shift 2 ;;
        --repetitions) [ "$#" -ge 2 ] || usage; case "$2" in ''|*[!0-9]*) usage ;; esac; [ "$2" -ge 1 ] && [ "$2" -le 10 ] || usage; repetitions=$2; shift 2 ;;
        --warmup) [ "$#" -ge 2 ] || usage; case "$2" in ''|*[!0-9]*) usage ;; esac; [ "$2" -le 10 ] || usage; warmup=$2; shift 2 ;;
        --seed) [ "$#" -ge 2 ] || usage; case "$2" in ''|*[!0-9]*) usage ;; esac; seed=$2; shift 2 ;;
        *) usage ;;
      esac
    done
    write_roots_env
    if [ -n "$case_id" ]; then run_args="--case $case_id"; fi
    compose exec -T comparison-runner /benchmark run $run_args --repetitions "$repetitions" --warmup "$warmup" --seed "$seed"
    ;;
  status) curl -fsS http://127.0.0.1:8090/api/v1/comparisons/latest ;;
  cancel) curl -fsS -X POST http://127.0.0.1:8090/api/v1/comparisons/latest/cancel ;;
  report) compose exec -T comparison-runner /benchmark report --dir /data ;;
  down) compose stop comparison-runner bench-oxl bench-rust bench-go floci-oxl floci-rust floci-go ;;
  *) usage ;;
esac
