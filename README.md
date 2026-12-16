<p align="center">
  <img src="docs/assets/banner.png" alt="leansplice: unified diffs for Lean 4" width="880">
</p>

<p align="center"><strong>Parse, render, generate and strict-apply unified diffs in Lean 4</strong></p>

<p align="center">
  <a href="https://github.com/conao3/lean-leansplice/actions/workflows/ci.yml"><img src="https://github.com/conao3/lean-leansplice/actions/workflows/ci.yml/badge.svg?branch=master" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/conao3/lean-leansplice" alt="License: Apache-2.0"></a>
  <a href="lean-toolchain"><img src="https://img.shields.io/badge/Lean-v4.36.0-blue" alt="Lean v4.36.0"></a>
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

With Nix:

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
defaults to three context lines. Use `-U N` to set a nonnegative context
count. Git generally requires `git apply --unidiff-zero` for patches made
with `-U 0`. Identical inputs produce an empty patch.

Use `-` for one stdin input per command. Use `--` before filenames starting
with a dash, or `./-` for a literal file named `-`. `--help` prints the
command syntax. Exit status is 0 on success, 1 on patch or I/O errors
(including output errors), and 2 for invalid arguments.

## Lean API

To use the library from a Lake project, add this to your `lakefile.toml` (use the
same Lean version as leansplice):

```toml
[[require]]
name = "leansplice"
git = "https://github.com/conao3/lean-leansplice.git"
rev = "master"
```

```lean
import Leansplice

def patchText := Leansplice.render (Leansplice.diff "old\n" "new\n")

def result : Except Leansplice.Error String := do
  let patch ← Leansplice.parse patchText
  Leansplice.apply patch "old\n"

#eval result -- Except.ok "new\n"
```

`Leansplice.diff` accepts optional `oldFile`, `newFile`, and `context`
arguments. Use nonempty labels without LF or tabs, and reserve `/dev/null` for
a missing file side. The default context is three lines, and nearby edits
share a hunk. Use `Leansplice.check patch source` to validate the same
constraints as `apply` without building the final output string.

## Supported patches

- One file, with `---` and `+++` headers, unified hunks, and an optional standard
  Git text prelude. Mode changes accompanying text hunks are ignored.
  Tab-separated timestamps after file labels are stripped. Rendering adds a
  tab delimiter after labels that contain spaces. Labels otherwise keep their
  original spelling and are never used to look up files.
- Line ranges may omit a count of one. Application checks both hunk
  coordinates, all context and removal lines, and their LF status; it never
  relocates a hunk. Bare empty lines within a hunk count as blank context.
  Text outside the hunks is copied as-is.
- Patch headers and markers use LF separators; CRs in file content are kept
  verbatim. Git's `\ No newline at end of file` markers are preserved. An empty
  patch is a no-op. Creation and deletion patches apply to and from empty
  text, including Git's header-only regular-file patches for an empty blob.
  That header-only form requires empty source text and keeps the Git prelude
  for rendering; the API uses placeholder labels on the side with no explicit
  file header.
- Binary, multi-file, rename, and mode-only patches are out of scope. There is
  no fuzz matching, three-way merge, or file writing in the library.

## Development

```sh
nix develop --command make check
nix build
```

With elan and a Git version that supports SHA-256 repositories on your PATH,
`make check` also runs directly. It builds with Lake, runs `make audit` to
check for proof placeholders and treat Lean warnings as errors, runs
`lake test`, and tests interoperability with `git diff` and `git apply`.

## Diff benchmark

Diff generation trims common edges and uses Myers' shortest edit script for
small edit distances. If the search exceeds 64 insertions and deletions, it
pairs occurrences of each line in order and keeps the longest increasing
chain of pairs. This avoids rescanning repeated lines; the fallback can
produce a larger patch than a globally shortest edit script.

To compare with the pre-change version, build its CLI in a separate worktree
and pass that executable to `make bench`:

```sh
git worktree add --detach ../leansplice-baseline 65aa67d
baseline="$(nix build path:../leansplice-baseline --no-link --print-out-paths)"
nix develop --command make bench BASELINE="$baseline/bin/leansplice"
```

The benchmark times the native `diff` CLI, including file reads and patch
rendering. It reports the median of five runs and checks the generated patch
with strict application before timing each case.

Example results on x86-64 Linux (Intel Xeon, Lean 4.36.0):

| Input | Before | After |
| --- | ---: | ---: |
| 8,000 changed records alternating with 8,000 identical separators | 21.136 s | 0.063 s |
| 100,000 lines with three replacements | 0.313 s | 0.141 s |

Licensed under Apache-2.0.
