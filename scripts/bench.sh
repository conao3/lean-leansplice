#!/usr/bin/env bash
set -euo pipefail

baseline="${1:-}"
current="$PWD/.lake/build/bin/leansplice"
if [[ ! -x "$current" ]]; then
  printf 'Executable not found: %s (run lake build first)\n' "$current" >&2
  exit 2
fi
if [[ -n "$baseline" && ! -x "$baseline" ]]; then
  printf 'Not an executable baseline: %s\n' "$baseline" >&2
  exit 2
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
old="$work/old"
new="$work/new"
TIMEFORMAT='%3R'

run_target() {
  local binary="$1" raise_stack="$2"
  shift 2
  if [[ "$raise_stack" == 1 ]]; then
    # Pre-optimization baselines (e.g. 65aa67d) used recursive diffing on 100k lines.
    (
      ulimit -S -s unlimited 2>/dev/null || ulimit -S -s "$(ulimit -H -s)" 2>/dev/null || true
      "$binary" "$@"
    )
  else
    "$binary" "$@"
  fi
}

MEASURED_MEDIAN=""
measure() {
  local binary="$1" raise_stack="$2" sample
  local -a times=()
  run_target "$binary" "$raise_stack" diff "$old" "$new" > "$work/change.patch"
  run_target "$binary" "$raise_stack" apply "$work/change.patch" "$old" > "$work/applied"
  cmp "$work/applied" "$new"
  for _ in 1 2 3 4 5; do
    { time run_target "$binary" "$raise_stack" diff "$old" "$new" >/dev/null 2>"$work/err"; } 2>"$work/time"
    read -r sample < "$work/time"
    times+=("$sample")
  done
  MEASURED_MEDIAN="$(printf '%s\n' "${times[@]}" | LC_ALL=C sort -n | sed -n '3p')"
}

report() {
  local name="$1" before='-' after
  if [[ -n "$baseline" ]]; then
    measure "$baseline" 1
    before="$MEASURED_MEDIAN"
  fi
  measure "$current" 0
  after="$MEASURED_MEDIAN"
  printf '%-32s %10s %10s\n' "$name" "$before" "$after"
}

export LC_ALL=C
printf '%-32s %10s %10s\n' 'Case (median seconds, 5 runs)' 'baseline' 'current'
awk 'BEGIN { for (i=0; i<8000; i++) printf "old %d\n---\n", i }' > "$old"
awk 'BEGIN { for (i=0; i<8000; i++) printf "new %d\n---\n", i }' > "$new"
report 'Repeated separators (16k lines)'

awk 'BEGIN { for (i=0; i<100000; i++) printf "line %d\n", i }' > "$old"
awk 'BEGIN {
  for (i=0; i<100000; i++) {
    if (i == 25000 || i == 50000 || i == 75000) printf "changed %d\n", i
    else printf "line %d\n", i
  }
}' > "$new"
report 'Mostly equal (100k lines)'
