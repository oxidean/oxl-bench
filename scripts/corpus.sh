#!/bin/sh
# Shared behavior corpus for the Oxl, Rust, and Go comparison backends.
#
#   scripts/corpus.sh verify   build all three child binaries and check every
#                              vector in backend/corpus.json against all three
#                              (default when no argument is given)
#   scripts/corpus.sh regen    recompute checksums from the binaries and
#                              rewrite backend/corpus.json
#
# The vectors include full-uint64 wrap seeds so mod-2^64 semantics stay
# identical in every language. The wrap seeds live only in this script
# (corpus.json numbers are read as signed int64 by the Oxl unit tests);
# verify exercises them through the three CLIs on every run.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$ROOT"
OUT=.local/corpus-bin
CORPUS=backend/corpus.json

VECTORS="integer-chain 42 1
integer-chain 42 2
integer-chain 42 17
integer-chain 42 1000
integer-chain 7 9999
integer-chain 4294967296 50
integer-chain 9223372036854775807 100
allocation-scan 42 1
allocation-scan 42 17
allocation-scan 42 1000
allocation-scan 7 65536
allocation-scan 9223372036854775807 1000
json-roundtrip 42 1
json-roundtrip 42 2
json-roundtrip 42 17
json-roundtrip 7 1000
json-roundtrip 9223372036854775807 100"

WRAP_VECTORS="integer-chain 18446744073709551615 10
allocation-scan 18446744073709551615 1000
json-roundtrip 18446744073709551615 1000"

build() {
  mkdir -p "$OUT"
  (cd backend/go && go build -o "$ROOT/$OUT/bench-go" .)
  (cd backend/rust && cargo build --quiet)
  oxl build backend/target.oxl -o "$ROOT/$OUT/bench-oxl"
  GO_BIN="$ROOT/$OUT/bench-go"
  RUST_BIN="$ROOT/backend/rust/target/debug/bench-rust"
  OXL_BIN="$ROOT/$OUT/bench-oxl"
}

checksum() { # case seed size: asserts three-way parity, prints the checksum
  case_id=$1; seed=$2; size=$3
  g=$("$GO_BIN" child "$case_id" "$seed" "$size")
  r=$("$RUST_BIN" --child "$case_id" "$seed" "$size")
  o=$("$OXL_BIN" "$case_id" "$seed" "$size")
  if [ "$g" != "$r" ] || [ "$g" != "$o" ]; then
    echo "MISMATCH $case_id $seed $size: go=$g rust=$r oxl=$o" >&2
    exit 1
  fi
  printf '%s' "$g"
}

check_wraps() {
  printf '%s\n' "$WRAP_VECTORS" | while IFS=' ' read -r case_id seed size; do
    [ -n "$case_id" ] || continue
    checksum "$case_id" "$seed" "$size" > /dev/null
  done
}

mode=${1:-verify}
build
case "$mode" in
  verify)
    jq -r '.workloads[] | [.case_id, (.seed | tostring), (.size | tostring), .checksum] | @tsv' "$CORPUS" |
    while IFS="$(printf '\t')" read -r case_id seed size expected; do
      got=$(checksum "$case_id" "$seed" "$size")
      if [ "$got" != "$expected" ]; then
        echo "MISMATCH $case_id $seed $size: corpus=$expected binaries=$got" >&2
        exit 1
      fi
    done
    check_wraps
    echo "corpus verified: $(jq '.workloads | length' "$CORPUS") workload vectors agree across Oxl, Rust, and Go (plus uint64 wrap vectors)"
    ;;
  regen)
    {
      echo '{'
      echo '  "comment": "Shared behavior corpus for the Oxl, Rust, and Go comparison backends. Every workload vector is cross-verified against all three child binaries (scripts/corpus.sh verify re-checks it; regen rewrites it). Seeds stay within signed int64 so the Oxl unit test can consume the same file; full-uint64 wrap vectors are verified by scripts/corpus.sh verify. invalid_requests are rejected by each service request validator with HTTP 400.",'
      echo '  "workloads": ['
      first=true
      printf '%s\n' "$VECTORS" | while IFS=' ' read -r case_id seed size; do
        [ -n "$case_id" ] || continue
        got=$(checksum "$case_id" "$seed" "$size")
        if $first; then first=false; else printf ','; fi
        printf '\n    {"case_id":"%s","seed":%s,"size":%s,"checksum":"%s"}' "$case_id" "$seed" "$size" "$got"
      done
      printf '\n  ],\n'
      echo '  "invalid_requests": ['
      cat <<'INVALID'
    {"case_id": "integer-chain", "seed": 42, "size": 0, "reason": "size below minimum"},
    {"case_id": "integer-chain", "seed": 42, "size": 100000001, "reason": "size above maximum"},
    {"case_id": "allocation-scan", "seed": 42, "size": 0, "reason": "size below minimum"},
    {"case_id": "allocation-scan", "seed": 42, "size": 268435457, "reason": "size above maximum"},
    {"case_id": "json-roundtrip", "seed": 42, "size": 0, "reason": "size below minimum"},
    {"case_id": "json-roundtrip", "seed": 42, "size": 1000001, "reason": "size above maximum"},
    {"case_id": "unknown-case", "seed": 42, "size": 10, "reason": "unknown case id"}
INVALID
      echo '  ]'
      echo '}'
    } > "$CORPUS"
    check_wraps
    echo "corpus regenerated: $(jq '.workloads | length' "$CORPUS") workload vectors cross-verified (plus uint64 wrap vectors)"
    ;;
  *)
    echo "usage: $0 [verify|regen]" >&2
    exit 2
    ;;
esac
