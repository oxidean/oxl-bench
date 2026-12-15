# oxl-bench

`oxl-bench` compares Oxl, Go, and Rust on the same workloads. It checks that all three produce matching results, then reports run time and memory use. The results help find where Oxl is slower or uses more memory without mistaking incorrect output for a performance gain.

The benchmark has five workloads: integer calculations, memory allocation, JSON processing, HTTP concurrency, and an end-to-end queue/storage case. See [issue #388](https://github.com/oxidean/oxl/issues/388) for the latest baseline and how runs should be compared.

## Run locally

Requirements: Podman or Docker with Compose support, Bun, Go, Rust, and the Oxl toolchain version pinned in `backend/Containerfile.oxl`.

Start the dashboard and single-language benchmark service:

```sh
podman compose up -d floci
./scripts/aws-setup.sh
./scripts/dev.sh
```

Open the local Vite URL printed by the script. The dashboard's Comparison tab controls the three-language suite; other tabs show single-language runs.

To run comparisons from the command line:

```sh
./scripts/compare.sh up
./scripts/compare.sh run --repetitions 10 --seed 42
./scripts/compare.sh report
./scripts/compare.sh down
```

For a quick check, use `--case integer-chain --repetitions 1 --warmup 0`. Runs and reports are stored under `.local/comparisons/`.

The comparison stack gives each language its own service and Floci database. The runner records workload and service measurements separately. It requires cgroup v2 to collect container resource counters; the command stops before dispatching workloads if those counters are unavailable. Comparison services are not exposed directly on host ports; use the dashboard, runner, or `compose exec` to reach them.

## Checks

The shared corpus in `backend/corpus.json` defines fixed input and expected-result vectors for all three implementations. Verify the built programs against it with:

```sh
./scripts/corpus.sh verify
```

Run the language-specific checks:

```sh
cd backend && oxl test main.oxl main_test.oxl
cd go && go test ./... && go vet ./...
cd rust && cargo test --locked
```

Run the SPA checks:

```sh
cd web
bun install --frozen-lockfile
bun run typecheck
bun run test
```

## Project map

- `backend/` — Oxl API, worker, benchmark program, and shared behavior corpus.
- `backend/go/`, `backend/rust/` — Go and Rust implementations.
- `benchmark/` — comparison runner and report generation.
- `web/` — Octane dashboard and browser tests.
- `scripts/compare.sh` — comparison stack and run commands.
- `scripts/corpus.sh` — shared workload-corpus checks.
- `compose.yaml` — local Floci and benchmark services.

`./scripts/dev.sh` builds and runs the local dashboard service. `./scripts/compare.sh` manages the separate comparison stack.
