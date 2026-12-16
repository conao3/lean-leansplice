#!/usr/bin/env bash
set -euo pipefail
ulimit -S -s 65536 2>/dev/null || ulimit -S -s "$(ulimit -H -s)"

export LC_ALL=C GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
splice="$(pwd)/.lake/build/bin/leansplice"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"
git init -q --object-format=sha1

check() {
  local name="$1" old="$2" new="$3" context="${4:-}" status=0
  local -a git_diff_args=() git_apply_args=() splice_diff_args=()
  if [[ -n "$context" ]]; then
    git_diff_args=(-U"$context")
    splice_diff_args=(-U "$context")
    if [[ "$context" == 0 ]]; then
      git_apply_args=(--unidiff-zero)
    fi
  fi
  printf '%s' "$old" > file
  printf '%s' "$new" > expected

  git diff --no-index --no-ext-diff --no-color --text "${git_diff_args[@]}" -- file expected \
    > git.patch || status=$?
  if [[ "$status" != 1 ]]; then
    printf 'git diff failed for %s: expected 1, got %s\n' "$name" "$status" >&2
    exit 1
  fi
  "$splice" apply git.patch file > result
  cmp expected result
  "$splice" apply --check git.patch file > result
  test ! -s result

  "$splice" diff "${splice_diff_args[@]}" file expected > splice.patch
  git apply "${git_apply_args[@]}" splice.patch
  cmp expected file
  printf 'Git interoperability: %s\n' "$name"
}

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

"$splice" --help > result 2> diagnostic
grep -q '^Usage: leansplice apply' result
test ! -s diagnostic
expect_failure 2 'expected apply or diff'
expect_failure 2 'expected exactly two inputs' apply --check file
expect_failure 2 'unexpected option' apply --bogus file
expect_failure 2 'at most one input' apply - - </dev/null
expect_failure 2 'at most one input' diff - -
expect_failure 2 '-U expects a nonnegative integer' diff -U -1 file expected
expect_failure 2 '-U expects a nonnegative integer' diff -U nope file expected
expect_failure 2 '-U expects a nonnegative integer' diff -U
expect_failure 1 'does not match' apply --check splice.patch expected
expect_failure 1 'does not match' apply splice.patch expected
expect_failure 1 'leansplice:' diff nonexistent expected
printf '%s' 'malformed patch' > malformed.patch
expect_failure 1 'patch line 1' apply malformed.patch file
printf '\377' > invalid-utf8
expect_failure 1 'non UTF-8' diff file - < invalid-utf8
printf 'CLI checks: options, stdin, dry run, diagnostics and exit statuses\n'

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
fi
