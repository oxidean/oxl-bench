#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$ROOT"
usage(){ echo "usage: $0 up|run|status|cancel|down [--case CASE --repetitions 1|10 --seed N]" >&2; exit 2; }
command=${1:-}; [ -n "$command" ] || usage; shift
case "$command" in
  up) podman compose --profile comparison up -d floci-oxl floci-rust floci-go bench-oxl bench-rust bench-go comparison-runner ;;
  run)
    case_id=""; repetitions=10; seed=42
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --case) [ "$#" -ge 2 ] || usage; case "$2" in integer-chain|allocation-scan|json-roundtrip|http-concurrency|queue-storage-e2e) case_id=$2 ;; *) usage ;; esac; shift 2 ;;
        --repetitions) [ "$#" -ge 2 ] || usage; case "$2" in 1|10) repetitions=$2 ;; *) usage ;; esac; shift 2 ;;
        --seed) [ "$#" -ge 2 ] || usage; case "$2" in ''|*[!0-9]*) usage ;; esac; seed=$2; shift 2 ;;
        *) usage ;;
      esac
    done
    if [ -z "$case_id" ] && [ "$repetitions" -ne 10 ]; then echo "suite requires 10 repetitions" >&2; exit 2; fi
    if [ -n "$case_id" ] && [ "$repetitions" -ne 1 ]; then echo "single-case smoke requires 1 repetition" >&2; exit 2; fi
    if [ -n "$case_id" ]; then podman compose --profile comparison exec -T comparison-runner /benchmark run --case "$case_id" --repetitions 1 --seed "$seed"; else podman compose --profile comparison exec -T comparison-runner /benchmark run --repetitions 10 --seed "$seed"; fi
    ;;
  status) curl -fsS http://127.0.0.1:8090/api/v1/comparisons/latest ;;
  cancel) curl -fsS -X POST http://127.0.0.1:8090/api/v1/comparisons/latest/cancel ;;
  down) podman compose --profile comparison stop comparison-runner bench-oxl bench-rust bench-go floci-oxl floci-rust floci-go ;;
  *) usage ;;
esac
