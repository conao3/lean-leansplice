<p align="center">
  <img src="docs/assets/banner.png" alt="leansplice: unified diffs for Lean 4" width="880">
</p>

<p align="center"><strong>Parse, render, generate and strict-apply unified diffs in Lean 4</strong></p>

<p align="center">
  <a href="https://github.com/conao3/lean-leansplice/actions/workflows/ci.yml"><img src="https://github.com/conao3/lean-leansplice/actions/workflows/ci.yml/badge.svg?branch=master" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/conao3/lean-leansplice" alt="License: Apache-2.0"></a>
  <a href="lean-toolchain"><img src="https://img.shields.io/badge/Lean-v4.37.1-blue" alt="Lean v4.37.1"></a>
  <a href="https://github.com/conao3/lean-leansplice/stargazers"><img src="https://img.shields.io/github/stars/conao3/lean-leansplice?style=flat" alt="GitHub stars"></a>
</p>

<p align="center">
  <a href="#try-the-cli">Try the CLI</a> |
  <a href="#lean-api">Lean API</a> |
  <a href="#supported-patches">Supported patches</a> |
  <a href="#development">Development</a> |
  <a href="#diff-benchmark">Diff benchmark</a>
</p>

# leansplice

Leansplice is a dependency-free Lean 4 library and CLI for parsing, rendering,
generating, and strictly applying unified diffs to a single UTF-8 text file.

The name pairs `lean` with `splice`, from splicing and applying unified diffs.

## Try the CLI

With Nix (supported on `x86_64-linux` and `aarch64-darwin`):

```sh
nix run github:conao3/lean-leansplice -- diff old.txt new.txt > change.patch
nix run github:conao3/lean-leansplice -- apply change.patch old.txt
```

Or clone the repository and build with [elan](https://github.com/leanprover/elan).
Elan reads the pinned version from `lean-toolchain`.

```sh
git clone https://github.com/conao3/lean-leansplice.git
cd lean-leansplice
lake build
.lake/build/bin/leansplice diff old.txt new.txt > change.patch
.lake/build/bin/leansplice apply change.patch old.txt > result.txt
# Validate without printing the patched text
.lake/build/bin/leansplice apply --check change.patch old.txt
# Generate a patch with no context lines
.lake/build/bin/leansplice diff -U 0 old.txt new.txt > change.patch
# Read the patch from stdin
.lake/build/bin/leansplice apply - old.txt < change.patch
```

`apply` reads the named source file and prints the result without modifying it.
If the patch is rejected, it prints a diagnostic to stderr and exits nonzero
without printing partial output. `apply --check` performs the same validation but
prints nothing on success. `diff` uses the labels `a/file` and `b/file` and
defaults to three context lines. Use `-U N` to set a nonnegative ASCII integer
context count. Git generally requires `git apply --unidiff-zero` for patches made
with `-U 0`. Identical inputs produce an empty patch.

Use `-` for one stdin input per command. Use `--` before filenames starting
with a dash, or `./-` for a literal file named `-`. `--help` or `-h` prints the
command syntax. Exit status is 0 on success (including `diff` when the inputs
differ, unlike `diff(1)`), 1 on patch or I/O errors (including stdout write or
broken-pipe errors), and 2 for invalid arguments.

Inputs are read into memory in full; callers handling untrusted data should
enforce input size limits externally. Large inputs (such as 100,000-line files)
run within the default 8 MB stack limit without raising `ulimit -s`.

## Lean API

To use the library from a Lake project, add `leansplice` to your `lakefile.toml`
with the same Lean version and pin `rev` to a full commit SHA for reproducible
builds:

```toml
[[require]]
name = "leansplice"
git = "https://github.com/conao3/lean-leansplice.git"
rev = "d752e111ee4cf1b5dfcd0cdca0160bc580113b6b"
```

```lean
import Leansplice

def patchText := Leansplice.render (Leansplice.diff "old\n" "new\n")

def result : Except Leansplice.Error String := do
  let patch ← Leansplice.parse patchText
  Leansplice.apply patch "old\n"

#eval result -- Except.ok "new\n"
```

Core types and functions in `Leansplice`:

- `Patch` (`.empty` or `.file header hunks`), `FileHeader`, `Hunk`, `LineRange`,
  `Edit`, `EditKind`, and `TextLine`.
- `Error`: `.parse line message` (one-based patch line) or `.apply hunk message`
  (one-based hunk index, or `1` for file-level checks).
- `parse : String → Except Error Patch` and `render : Patch → String`.
- `apply : Patch → String → Except Error String` and
  `check : Patch → String → Except Error Unit` (proved equivalent on errors via
  `check_eq_apply_map`).
- `diff : String → String → (oldFile := "a/file") → (newFile := "b/file") → (context := 3) → Patch`.
- `Patch.validate : Patch → Except Error Unit` to check constructed patches or
  custom `diff` labels before calling `render`.

`Leansplice.diff` accepts optional `oldFile`, `newFile`, and `context`
arguments. Use nonempty labels without LF, CR, or tabs, and reserve `/dev/null`
for a missing file side; call `patch.validate` when labels come from external
inputs. The default context is three lines, and nearby edits share a hunk.

## Supported patches

- One file, with `---` and `+++` headers, unified hunks, and an optional standard
  Git text prelude for regular file modes (`100644` and `100755`). Regular mode
  changes (`old mode` / `new mode`) accompanying text hunks do not block text
  application and are omitted by `render`. Tab-separated timestamps after file
  labels are stripped. Rendering adds a tab delimiter after labels that contain
  spaces. Labels otherwise keep their original spelling and are never used to
  look up files.
- Line ranges may omit a count of one. Application checks both hunk
  coordinates, all context and removal lines, and their LF status; it never
  relocates a hunk. Bare empty lines within a hunk count as blank context.
  Text outside the hunks is copied as-is.
- Patch headers and markers must use LF line endings; CRs inside hunk content
  lines are kept verbatim. English `\ No newline at end of file` markers are
  preserved. An empty patch is a no-op. Creation and deletion patches require
  `/dev/null` on the missing side (with `0,0` hunk ranges on that side) and apply
  to and from empty text, including Git's header-only regular-file patches for
  an empty blob. That header-only form keeps the Git prelude for rendering and
  uses placeholder labels on the side with no explicit file header.
- Out of scope: binary, multi-file, rename or copy, submodule, symbolic-link,
  and mode-only patches; `git format-patch` headers and trailers; CRLF-delimited
  patch headers or markers; translated non-English no-newline markers; and
  unquoting of Git C-escaped paths. There is no fuzz matching, three-way merge,
  or file writing in the library.

## Development

```sh
nix fmt -- --ci
nix develop --command make check
nix build --no-link
```

With elan and a Git version that supports SHA-256 repositories on your PATH,
`make check` also runs directly. It builds both the library/CLI and the test
driver with `lake build --wfail`, checks for proof placeholders in `make audit`,
runs `lake test`, and tests interoperability with `git diff` and `git apply`.
`nix build` compiles with `--wfail`, runs `lake test` in `checkPhase`, and runs
`leansplice --help` in `installCheckPhase`.

## Diff benchmark

Diff generation trims common edges and uses Myers' shortest edit script for
small edit distances. If the search exceeds 64 insertions and deletions, it
pairs occurrences of each line in order and keeps the longest increasing
chain of pairs. This avoids rescanning repeated lines; the fallback can
produce a larger patch than a globally shortest edit script.

Run the benchmark on the current checkout alone:

```sh
nix develop --command make bench
```

To compare against the pre-optimization baseline commit `65aa67d` (which used
`Lean.Diff.diff`), build that baseline CLI in a separate worktree and pass it to
`make bench`:

```sh
git worktree add --detach ../leansplice-baseline 65aa67d
baseline="$(nix build path:../leansplice-baseline --no-link --print-out-paths)"
nix develop --command make bench BASELINE="$baseline/bin/leansplice"
```

The benchmark times the native `diff` CLI, including file reads and patch
rendering. It reports the median of five runs and checks the generated patch
with strict application before timing each case.

Historical comparison recorded on x86-64 Linux (Intel Xeon, Lean 4.36.0 at the
time `65aa67d` was measured):

| Input | Before (`65aa67d`) | After |
| --- | ---: | ---: |
| 8,000 changed records alternating with 8,000 identical separators | 21.136 s | 0.063 s |
| 100,000 lines with three replacements | 0.313 s | 0.141 s |

Licensed under Apache-2.0.
