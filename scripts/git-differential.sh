#!/usr/bin/env bash
set -euo pipefail

export LC_ALL=C GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
splice="$(pwd)/.lake/build/bin/leansplice"
if [[ ! -x "$splice" ]]; then
  printf 'Executable not found: %s (run lake build first)\n' "$splice" >&2
  exit 2
fi

version="$(sed -n 's/^version = "\(.*\)"$/\1/p' lakefile.toml)"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"
git init -q --object-format=sha1

check() {
  local name="$1" old="$2" new="$3" context="${4:-}" status=0
  local -a git_diff_args=() git_apply_args=() splice_diff_args=()
  if [[ -n "$context" ]]; then
    git_diff_args=(-U"$context")
    splice_diff_args=(-U"$context")
    if [[ "$context" == 0 ]]; then
      git_apply_args=(--unidiff-zero)
    fi
  fi
  printf '%s' "$old" > file
  printf '%s' "$new" > expected

  git diff --no-index --no-ext-diff --no-color --text \
    ${git_diff_args[@]+"${git_diff_args[@]}"} -- file expected > git.patch || status=$?
  if [[ "$old" == "$new" ]]; then
    if [[ "$status" != 0 ]]; then
      printf 'git diff failed for identical %s: expected 0, got %s\n' "$name" "$status" >&2
      exit 1
    fi
    test ! -s git.patch
    "$splice" diff ${splice_diff_args[@]+"${splice_diff_args[@]}"} file expected > splice.patch
    test ! -s splice.patch
    "$splice" apply splice.patch file > result
    cmp expected result
    return
  fi
  if [[ "$status" != 1 ]]; then
    printf 'git diff failed for %s: expected 1, got %s\n' "$name" "$status" >&2
    exit 1
  fi
  "$splice" apply git.patch file > result
  cmp expected result
  "$splice" apply --check git.patch file > result
  test ! -s result

  "$splice" diff ${splice_diff_args[@]+"${splice_diff_args[@]}"} file expected > splice.patch
  git apply --whitespace=nowarn ${git_apply_args[@]+"${git_apply_args[@]}"} splice.patch
  cmp expected file
  printf 'Git interoperability: %s\n' "$name"
}

check identical $'same\nlast' $'same\nlast'
check replacement $'before\nold\nafter\n' $'before\nnew\nafter\n'
check both-no-final-lf $'before\nold' $'before\nnew'
check add-final-lf $'before\nsame' $'before\nsame\n'
check remove-final-lf $'before\nsame\n' $'before\nsame'
check unterminated-context $'old\nend' $'new\nend'
check blank-and-unicode $'begin\n\né\nend\n' $'begin\n\n文\nend\n'
check crlf $'old\r\nend\r\n' $'new\r\nend\r\n'
check mixed-line-endings $'old\r\nkeep\nlast\r' $'new\nkeep\r\nlast\r\n'
check header-like-content $'before\n-- old\n\\ No newline at end of file\nafter\n' \
  $'before\n++ new\n\\ No newline at end of file\nafter\n'
check multiple-hunks $'old\n1\n2\n3\n4\n5\n6\n7\nremove\nend\n' \
  $'new\nextra\n1\n2\n3\n4\n5\n6\n7\nend\n'
check zero-context $'a\nremove\nb\nreplace\nc\nend\n' $'a\nb\nchanged\nc\nadd\nend\n' 0
check one-context $'a\nold\nb\nc\nd\ne\nlast\n' $'a\nnew\nb\nc\nd\ne\nfinal\n' 1
check empty-source '' $'one\n'
check empty-target $'one\n' ''

alphabet=('alpha' '---' '' 'spaced line' $'with-cr\r' 'omega')
seed=17
gen_random_blob() {
  local count="$1" i idx out=""
  for ((i = 0; i < count; i++)); do
    seed=$(( (1664525 * seed + 1013904223) % 4294967296 ))
    idx=$(( (seed / 256) % ${#alphabet[@]} ))
    out+="${alphabet[$idx]}"
    if (( i + 1 < count || (seed >> 31) == 0 )); then
      out+=$'\n'
    fi
  done
  RANDOM_BLOB="$out"
}

for ((case_idx = 0; case_idx < 20; case_idx++)); do
  seed=$(( (1664525 * seed + 1013904223) % 4294967296 ))
  old_lines=$(( (seed >> 16) % 24 ))
  gen_random_blob "$old_lines"
  rand_old="$RANDOM_BLOB"
  seed=$(( (1664525 * seed + 1013904223) % 4294967296 ))
  new_lines=$(( (seed >> 16) % 24 ))
  gen_random_blob "$new_lines"
  rand_new="$RANDOM_BLOB"
  ctx=$(( case_idx % 4 ))
  check "random-$case_idx" "$rand_old" "$rand_new" "$ctx"
done

printf 'created\n' > expected
status=0
git diff --no-index --no-ext-diff --no-color -- /dev/null expected > git.patch || status=$?
test "$status" -eq 1
touch empty
"$splice" apply git.patch empty > result
cmp expected result

status=0
git diff --no-index --no-ext-diff --no-color -- expected /dev/null > git.patch || status=$?
test "$status" -eq 1
"$splice" apply git.patch expected > result
cmp empty result
printf 'Git interoperability: creation and deletion headers\n'

expect_failure() {
  local code="$1" reason="$2" status=0
  shift 2
  "$splice" "$@" > result 2>diagnostic || status=$?
  if [[ "$status" != "$code" ]]; then
    printf 'Expected status %s, got %s for: %s\n' "$code" "$status" "$*" >&2
    cat diagnostic >&2
    exit 1
  fi
  test ! -s result
  grep -F -- "$reason" diagnostic >/dev/null
}

for format in sha1 sha256; do
  git init -q --object-format="$format" "git-$format"
  touch "git-$format/empty with spaces"
  git -C "git-$format" add 'empty with spaces'
  git -C "git-$format" diff --cached --no-ext-diff --no-color > empty-create.patch
  git -C "git-$format" diff --cached --no-ext-diff --no-color --full-index -R > empty-delete.patch
  for patch in empty-create.patch empty-delete.patch; do
    "$splice" apply "$patch" empty > result
    cmp empty result
    "$splice" apply --check "$patch" empty > result
    cmp empty result
    expect_failure 1 'empty' apply --check "$patch" expected
  done
  printf 'Git interoperability: empty-file creation and deletion (%s)\n' "$format"
done

printf 'before\nold\nafter\n' > file
printf 'before\nnew\nafter\n' > expected
"$splice" diff -U 0 file expected > splice.patch
grep -Fxq '@@ -2 +2 @@' splice.patch
"$splice" diff file expected > default.patch
grep -Fxq '@@ -1,3 +1,3 @@' default.patch
"$splice" diff -U 9 file file > result
cmp empty result
"$splice" apply empty file > result
cmp file result

"$splice" apply - file < splice.patch > result
cmp expected result
"$splice" apply splice.patch - < file > result
cmp expected result
"$splice" diff -U 0 file - < expected > result
cmp splice.patch result
"$splice" diff -U 0 - expected < file > result
cmp splice.patch result
cp splice.patch ./--
cp file ./-
"$splice" apply -- -- ./- > result
cmp expected result

for option in -U0 '--unified=0' '--unified 0'; do
  # shellcheck disable=SC2086
  "$splice" diff $option file expected > result
  cmp splice.patch result
done

"$splice" diff --label 'a/my file' --label=b/new file expected > labels.patch
printf -- '--- a/my file\t\n+++ b/new\n' > expected-labels
head -n 2 labels.patch | cmp expected-labels -
"$splice" diff --label a/only -U 0 file expected > labels.patch
printf -- '--- a/only\n+++ b/file\n' > expected-labels
head -n 2 labels.patch | cmp expected-labels -
"$splice" diff --label /dev/null --label b/created empty expected > creation.patch
git apply --check creation.patch
"$splice" apply creation.patch empty > result
cmp expected result
"$splice" diff --label a/file --label /dev/null file empty > deletion.patch
git apply --check deletion.patch
"$splice" apply deletion.patch file > result
cmp empty result

expect_output() {
  local pattern="$1"
  shift
  "$splice" "$@" > result 2> diagnostic
  grep -Eq -- "$pattern" result
  test ! -s diagnostic
}
for option in --help -h; do
  expect_output '^Usage: leansplice apply' "$option"
  expect_output '^Usage: leansplice apply \[--check\]' apply "$option"
  expect_output '^Usage: leansplice diff \[-U N\]' diff "$option"
  expect_output '^Usage: leansplice diff \[-U N\]' diff -U 0 "$option"
done
for option in --version -V; do
  expect_output "^leansplice ${version//./\\.}\$" "$option"
done
expect_failure 2 'expected apply or diff'
expect_failure 2 'expected exactly two inputs' apply --check file
expect_failure 2 'unexpected option' apply --bogus file
expect_failure 2 'at most one input' apply - - </dev/null
expect_failure 2 'at most one input' diff - -
expect_failure 2 '-U expects a nonnegative integer' diff -U -1 file expected
expect_failure 2 '-U expects a nonnegative integer' diff -U nope file expected
expect_failure 2 '-U expects a nonnegative integer' diff -U 1_0 file expected
expect_failure 2 '-U expects a nonnegative integer' diff -U
expect_failure 2 '-U expects a nonnegative integer' diff -U-1 file expected
expect_failure 2 '--unified expects a nonnegative integer' diff --unified
expect_failure 2 '--unified expects a nonnegative integer' diff --unified= file expected
expect_failure 2 '--label expects a label' diff --label
expect_failure 2 'at most twice' diff --label a --label b --label c file expected
expect_failure 2 'unexpected option' diff file -U0 expected
expect_failure 2 'unexpected option' diff --bogus file expected
expect_failure 1 'labels must be nonempty' diff --label= file expected
expect_failure 1 'cannot both be /dev/null' diff --label /dev/null --label /dev/null empty empty
expect_failure 1 'requires empty source text' diff --label /dev/null file expected
expect_failure 1 'must produce empty text' diff --label a --label /dev/null file expected
expect_failure 1 'does not match' apply --check splice.patch expected
expect_failure 1 'does not match' apply splice.patch expected
expect_failure 1 'leansplice:' diff nonexistent expected
printf '%s' 'malformed patch' > malformed.patch
expect_failure 1 'patch line 1' apply malformed.patch file
printf '\377' > invalid-utf8
expect_failure 1 'non UTF-8' diff file - < invalid-utf8
printf 'CLI checks: options, stdin, dry run, diagnostics and exit statuses\n'

awk 'BEGIN { for (i = 0; i < 100000; i++) printf "line %d\n", i }' > large-old
awk 'BEGIN {
  for (i = 0; i < 100000; i++) {
    if (i == 25000 || i == 50000 || i == 75000) printf "changed %d\n", i
    else printf "line %d\n", i
  }
}' > large-new
"$splice" diff large-old large-new > large.patch
"$splice" apply large.patch large-old > large-result
cmp large-new large-result
printf 'Default stack check: 100k-line diff and apply\n'

check_closed_pipe() {
  local writer_status=0 diagnostic=""
  {
    "$splice" apply large.patch large-old 2>pipe-error || writer_status=$?
    printf '%s\n' "$writer_status" > writer-status
  } | head -c 1 >/dev/null || true
  read -r writer_status < writer-status
  if [[ "$writer_status" -eq 1 ]]; then
    read -r diagnostic < pipe-error
    [[ "$diagnostic" == leansplice:* ]]
  elif [[ "$writer_status" -ne 141 ]]; then
    printf 'Unexpected closed-pipe writer status: %s\n' "$writer_status" >&2
    cat pipe-error >&2
    exit 1
  fi
  printf 'CLI handles closed output pipe (status %s)\n' "$writer_status"
}
check_closed_pipe

if [[ -c /dev/full ]]; then
  check_output_failure() {
    local status=0 diagnostic
    "$splice" "$@" >/dev/full 2>output-error || status=$?
    test "$status" -eq 1
    read -r diagnostic < output-error
    [[ "$diagnostic" == leansplice:* ]]
    printf 'CLI reports stdout failure: %s\n' "$1"
  }

  check_output_failure diff file expected
  check_output_failure apply splice.patch file
  "$splice" apply --check splice.patch file >/dev/full
else
  printf 'SKIP: /dev/full stdout failure check (device unavailable)\n'
fi

printf 'x\n' > left
printf 'y\n' > right
printf 'X\n' > upper-left
printf 'Y\n' > upper-right
status=0
git diff --no-index --no-color left upper-left > batch.patch || status=$?
test "$status" -eq 1
"$splice" diff right upper-right >> batch.patch
"$splice" apply --multi batch.patch left right > result
printf '["X\\n","Y\\n"]\n' > batch.expected
cmp batch.expected result
"$splice" apply --multi --check - left right < batch.patch > result
test ! -s result
expect_failure 1 'file 2: hunk 1' apply --multi batch.patch left left
expect_failure 1 'expected 2 source texts' apply --multi batch.patch left
printf 'extra\nx\n' > moved
"$splice" apply --multi --relocate 1 batch.patch moved right > result
printf '["extra\\nX\\n","Y\\n"]\n' > batch.expected
cmp batch.expected result
"$splice" diff left upper-left > single.patch
printf 'extra\nx\nx\n' > ambiguous
expect_failure 1 'ambiguous relocation' apply --check --relocate 2 single.patch ambiguous
expect_failure 2 'nonnegative integer' apply --relocate -1 single.patch moved
"$splice" apply --relocate 1 single.patch moved > result
printf 'extra\nX\n' > relocated.expected
cmp relocated.expected result

printf 'x\ny\n' > base
printf 'X\ny\n' > ours
printf 'x\nY\n' > theirs
"$splice" merge base ours - < theirs > result
printf 'X\nY\n' > clean.expected
cmp clean.expected result
status=0
"$splice" merge left upper-left right > result || status=$?
test "$status" -eq 1
printf '<<<<<<< ours\nX\n=======\ny\n>>>>>>> theirs\n' > conflict.expected
cmp conflict.expected result
expect_failure 2 'at most one input' merge - - right
expect_failure 2 'expected BASE' merge left right
printf 'CLI batch, relocation and merge checks passed\n'
