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
  <a href="#proofs">Proofs</a> |
  <a href="#supported-patches">Supported patches</a> |
  <a href="#development">Development</a> |
  <a href="#diff-benchmark">Diff benchmark</a>
</p>

# leansplice

Patch tools guess. When a hunk does not match its line numbers, `patch` searches
nearby lines and applies it there, and the paths in the patch decide which files
change. A patch for another version of a file can land in the wrong place without
an error.

leansplice applies a unified diff to one text at its exact coordinates or
rejects it, and never writes a file:

```sh
nix run github:conao3/lean-leansplice -- apply change.patch old.txt
```

Before, `old.txt` and `change.patch`:

```text
host = localhost
port = 8080
debug = true
```

```diff
--- a/file
+++ b/file
@@ -1,3 +1,3 @@
 host = localhost
-port = 8080
+port = 9090
 debug = true
```

After, on stdout:

```text
host = localhost
port = 9090
debug = true
```

With one more line at the top of the file, GNU `patch` moves the hunk, and
leansplice exits with status 1 and prints no text:

```console
$ patch moved.txt change.patch
patching file moved.txt
Hunk #1 succeeded at 2 (offset 1 line).
$ leansplice apply change.patch moved.txt
leansplice: hunk 1: source line 1 does not match
```

leansplice is also a Lean 4 library without dependencies. Lean checks the proof
that [applying a generated diff gives the target text](#proofs), for all texts.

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
.lake/build/bin/leansplice diff -U0 old.txt new.txt > change.patch
# Name the files in the patch headers
.lake/build/bin/leansplice diff --label a/app.conf --label b/app.conf old.txt new.txt
# Read the patch from stdin
.lake/build/bin/leansplice apply - old.txt < change.patch
```

`apply` reads the named source file and prints the result without modifying it.
If the patch is rejected, it prints a diagnostic to stderr and exits nonzero
without printing partial output. `apply --check` performs the same validation but
prints nothing on success.

| `diff` option | Meaning |
| --- | --- |
| `-U N`, `-UN`, `--unified N`, `--unified=N` | Print `N` context lines, a nonnegative ASCII integer. The default is 3. |
| `--label LABEL`, `--label=LABEL` | Name the old file, and the new file when repeated. The defaults are `a/file` and `b/file`. `/dev/null` marks a missing file and requires empty text on that side. |

Git generally requires `git apply --unidiff-zero` for patches made with `-U 0`.
Identical inputs produce an empty patch.

Options come before the file operands. Use `-` for one stdin input per command.
Use `--` before filenames starting with a dash, or `./-` for a literal file named
`-`. `--help` or `-h` prints the command syntax, also after `apply` or `diff`, and
`--version` or `-V` prints the version. Exit status is 0 on success (including
`diff` when the inputs differ, unlike `diff(1)`), 1 on patch, label, or I/O errors
(including stdout write or broken-pipe errors), and 2 for invalid arguments.

Inputs are read into memory in full; callers handling untrusted data should
enforce input size limits externally. Large inputs (such as 100,000-line files)
run within the default 8 MB stack limit without raising `ulimit -s`.

## Lean API

To use the library from a Lake project, add `leansplice` to your `lakefile.toml`
with the same Lean version:

```toml
[[require]]
name = "leansplice"
git = "https://github.com/conao3/lean-leansplice.git"
rev = "v0.2.0"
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
- `Error`: `.parse line message` (one-based patch line), `.apply hunk message`
  (one-based hunk index), or `.file message` (the patch as a whole).
- `parse : String → Except Error Patch` and `render : Patch → String`.
- `apply : Patch → String → Except Error String` and
  `check : Patch → String → Except Error Unit`.
- `diff`, which takes two texts and optional `oldFile`, `newFile`, and `context`
  arguments, and returns a `Patch`. Its labels are `FileLabel`s, checked at compile
  time for literals: `(oldFile := { value := "a/app.conf" })`.
- `diff?`, which takes its two labels as `String`s, accepts `/dev/null` for a side
  without text, and returns `Except Error Patch`. `FileLabel.ofString?` checks one
  label at run time.
- `Patch.validate : Patch → Except Error Unit` to check constructed patches before
  calling `render`. Patches from `parse`, `diff`, and `diff?` are valid.

A label is nonempty and has no LF, CR, or tab. An empty text does not say whether
its file exists, so `diff` keeps its labels for empty texts; use `diff?` with
`/dev/null` for a file that is created or deleted. `Hunk.sectionHeader` is the text
after `@@` and one space, or `none`. The default context is three lines, and nearby
edits share a hunk.

## Proofs

`import Leansplice.Proofs` provides these theorems, which use no axioms beyond
those of Lean's standard library:

| Theorem | Statement |
| --- | --- |
| `apply_diff` | `apply (diff source target …) source = .ok target` for all texts, labels, and context counts |
| `validate_diff` | `(diff source target …).validate = .ok ()` |
| `apply_diff?` | a patch that `diff?` returns is valid and turns its source into its target |
| `Internal.joinText_splitText` | splitting a text into lines and joining them gives the same text |
| `LineRange.offset_atOffset`, `LineRange.atOffset_offset` | line ranges and offsets convert both ways |

`check_eq_apply_map`, in `Leansplice` itself, states that `check` succeeds or fails
with the same error as `apply`. The diff proof holds for any line matcher, so the
matching heuristics affect only the size of a patch. That `parse` inverts `render`
is tested and not proved.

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
  lines are kept verbatim. Any line that starts with a backslash and a space marks a
  missing final newline, as Git and GNU diff translate the text; rendering writes
  `\ No newline at end of file`. An empty patch is a no-op. Creation and deletion patches require
  `/dev/null` on the missing side (with `0,0` hunk ranges on that side) and apply
  to and from empty text, including Git's header-only regular-file patches for
  an empty blob. That header-only form keeps the Git prelude for rendering and
  uses placeholder labels on the side with no explicit file header.
- Out of scope: binary, multi-file, rename or copy, submodule, symbolic-link,
  and mode-only patches; `git format-patch` headers and trailers; CRLF-delimited
  patch headers or markers; and unquoting of Git C-escaped paths. There is no fuzz matching, three-way merge,
  or file writing in the library.

## Development

```sh
nix fmt -- --ci
nix develop --command make check
nix develop --command make audit
nix build --no-link
```

`make check` builds the library, proofs, CLI, and tests with `lake build --wfail`,
runs [leankeel](https://github.com/conao3/rust-leankeel) to reject `sorry`, custom
or non-standard axioms, and unsafe or foreign implementations, runs `lake test`,
and tests interoperability with `git diff` and `git apply`. `make audit` runs
[leanassay](https://github.com/conao3/lean-leanassay), which breaks the audited
functions in many small ways and checks that the theorems notice. Both need the
tools of the Nix development shell; with elan alone, use `lake build` and
`lake test`. `nix build` compiles with `--wfail`, runs `lake test` in `checkPhase`,
and runs `leansplice --help` in `installCheckPhase`.

## Diff benchmark

![Diff throughput of leansplice and git in million input lines per second](docs/assets/benchmark.svg)

| Input | Input lines | leansplice, million lines/s | git, million lines/s | leansplice, changed lines | git, changed lines |
| --- | ---: | ---: | ---: | ---: | ---: |
| `typescript.js` 5.7.3 to 5.8.3 | 397,788 | 0.75 | 3.31 | 1,628 | 1,628 |
| `typescript.js` 5.8.3 to 5.9.3 | 399,396 | 0.69 | 3.25 | 17,146 | 17,152 |
| `lib.dom.d.ts` 5.8.3 to 5.9.3 | 69,039 | 0.78 | 1.73 | 19,401 | 19,465 |

The inputs are files of TypeScript releases from the npm registry, checked against
SHA-256 hashes. The input lines are those of both files. Each rate is the median of
five CLI runs on x86-64 Linux, including file reads and patch rendering, and every
patch is applied and compared with the target first. Git is faster; the patches
have about the same size.

Diff generation trims common edges and uses Myers' shortest edit script for up to
64 insertions and deletions. For larger changes it first matches the lines that
occur once in each file, as patience diff does, and then matches each block between
them with Myers' algorithm, or by pairing the occurrences of each line in order when
the block needs more than 64 edits. The result can be larger than a shortest edit
script.

```sh
nix develop --command make bench
# Compare with another build, and write the chart
nix develop --command make bench BASELINE=/path/to/leansplice SVG=docs/assets/benchmark.svg
```

## Name

The name pairs `lean` with `splice`, from splicing and applying unified diffs.

## License

Apache-2.0
