#!/usr/bin/env bash
# Measure `leansplice diff` and `git diff` on published TypeScript releases.
# usage: bench.sh [--baseline LEANSPLICE] [--svg FILE]
set -euo pipefail

usage() {
  printf 'usage: %s [--baseline LEANSPLICE] [--svg FILE]\n' "$0" >&2
  exit 2
}

baseline="" svg=""
while (($#)); do
  case "$1" in
    --baseline) baseline="${2-}"; shift 2 || usage ;;
    --svg) svg="${2-}"; shift 2 || usage ;;
    *) usage ;;
  esac
done

current="$PWD/.lake/build/bin/leansplice"
for binary in "$current" ${baseline:+"$baseline"}; do
  if [[ ! -x "$binary" ]]; then
    printf 'Executable not found: %s (run lake build first)\n' "$binary" >&2
    exit 2
  fi
done

export LC_ALL=C GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
cache="${XDG_CACHE_HOME:-$HOME/.cache}/leansplice-bench"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$cache"

sha256() {
  if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d ' ' -f 1
}

fetch() {
  local version="$1" expected="$2" archive="$cache/typescript-$1.tgz"
  if [[ ! -f "$archive" ]]; then
    curl -fsSL -o "$work/$version.tgz" \
      "https://registry.npmjs.org/typescript/-/typescript-$version.tgz"
    mv "$work/$version.tgz" "$archive"
  fi
  if [[ "$(sha256 "$archive")" != "$expected" ]]; then
    printf 'SHA-256 mismatch: %s\n' "$archive" >&2
    exit 1
  fi
  mkdir "$work/$version"
  tar -xzf "$archive" -C "$work/$version" package/lib/typescript.js package/lib/lib.dom.d.ts
}

fetch 5.7.3 80cfca1254bab8e81d639178e42d6406d856fba6e34cad60d1ab50ee6e5f7ebb
fetch 5.8.3 72e75dbeb92c2e6eb9a34cb59d74fab5c2ee6f32a0324a89405f6165d5a08374
fetch 5.9.3 10e108c9cf7d5f2879053dff18515fb405abf2ccef63eaaf017d9c571687a1d3

TIMEFORMAT='%3R'

git_diff() {
  local status=0
  git diff --no-index --no-ext-diff --no-color -- "$1" "$2" || status=$?
  [[ "$status" -eq 1 ]]
}

# measure CASE TOOL COMMAND...: add a row with the median of five runs.
measure() {
  local name="$1" tool="$2" sample seconds lines changed
  local -a times=()
  shift 2
  "$@" "$old" "$new" > "$work/patch"
  "$current" apply "$work/patch" "$old" | cmp - "$new"
  changed="$(sed '1,/^+++ /d' "$work/patch" | grep -c '^[-+]')"
  for _ in 1 2 3 4 5; do
    { time "$@" "$old" "$new" >/dev/null 2>"$work/err"; } 2>"$work/time"
    read -r sample < "$work/time"
    times+=("$sample")
  done
  seconds="$(printf '%s\n' "${times[@]}" | sort -n | sed -n '3p')"
  lines="$(cat "$old" "$new" | wc -l)"
  awk -v name="$name" -v tool="$tool" -v s="$seconds" -v lines="$lines" -v changed="$changed" \
    'BEGIN { printf "%s\t%s\t%d\t%.2f\t%d\n", name, tool, lines, lines / s / 1000000, changed }' \
    >> "$work/rows"
}

run_case() {
  local name="$1" file="$4"
  old="$work/$2/package/lib/$file"
  new="$work/$3/package/lib/$file"
  measure "$name" 'leansplice diff' "$current" diff
  measure "$name" 'git diff' git_diff
  if [[ -n "$baseline" ]]; then measure "$name" baseline "$baseline" diff; fi
}

run_case 'typescript.js 5.7.3 to 5.8.3' 5.7.3 5.8.3 typescript.js
run_case 'typescript.js 5.8.3 to 5.9.3' 5.8.3 5.9.3 typescript.js
run_case 'lib.dom.d.ts 5.8.3 to 5.9.3' 5.8.3 5.9.3 lib.dom.d.ts

awk -F '\t' '
  BEGIN {
    print "| Input | Tool | Input lines | Million lines/s (higher is better) | Changed lines in patch |"
    print "| --- | --- | ---: | ---: | ---: |"
  }
  { printf "| %s | `%s` | %d | %s | %d |\n", $1, $2, $3, $4, $5 }
' "$work/rows"

if [[ -n "$svg" ]]; then
  awk -F '\t' '
    $2 != "baseline" {
      if (!($1 in seen)) { seen[$1] = 1; names[++n] = $1 }
      rate[$1, $2] = $4
      if ($4 > top) top = $4
    }
    function text(x, y, size, fill, anchor, value) {
      printf "<text x=\"%d\" y=\"%d\" font-size=\"%d\" fill=\"%s\" text-anchor=\"%s\">%s</text>\n", x, y, size, fill, anchor, value
    }
    function bar(y, value, fill,    w) {
      w = value * 520 / limit
      printf "<path d=\"M230 %d h%.1f a4 4 0 0 1 4 4 v10 a4 4 0 0 1 -4 4 h-%.1f z\" fill=\"%s\"/>\n", y, w - 4, w - 4, fill
      text(230 + w + 8, y + 14, 13, "#191919", "start", value)
    }
    END {
      limit = int(top) + 1
      height = 96 + n * 64 + 34
      printf "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 820 %d\" width=\"820\" height=\"%d\" font-family=\"system-ui, sans-serif\" role=\"img\" aria-label=\"Diff throughput of leansplice and git\">\n", height, height
      printf "<rect width=\"820\" height=\"%d\" fill=\"#ffffff\"/>\n", height
      text(20, 30, 17, "#191919", "start", "Diff throughput, million input lines per second")
      text(20, 50, 13, "#666666", "start", "Higher is better. Median of five CLI runs.")
      print "<rect x=\"230\" y=\"65\" width=\"12\" height=\"12\" rx=\"2\" fill=\"#257de0\"/>"
      text(248, 76, 13, "#666666", "start", "leansplice diff")
      print "<rect x=\"360\" y=\"65\" width=\"12\" height=\"12\" rx=\"2\" fill=\"#f47230\"/>"
      text(378, 76, 13, "#666666", "start", "git diff")
      bottom = 96 + n * 64 - 8
      for (i = 0; i <= limit; i++) {
        x = 230 + i * 520 / limit
        printf "<path d=\"M%.1f 92 V%d\" stroke=\"%s\"/>\n", x, bottom, i ? "#e1e0d9" : "#c3c2b7"
        text(x, bottom + 20, 12, "#898781", "middle", i)
      }
      for (i = 1; i <= n; i++) {
        y = 100 + (i - 1) * 64
        text(218, y + 24, 13, "#191919", "end", names[i])
        bar(y, rate[names[i], "leansplice diff"], "#257de0")
        bar(y + 20, rate[names[i], "git diff"], "#f47230")
      }
      print "</svg>"
    }
  ' "$work/rows" > "$svg"
fi
