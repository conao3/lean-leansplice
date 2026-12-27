# leansplice Reference: CLI, Lean API, Proofs & Benchmarks

## CLI Usage

Build from source with `elan` (`lake build`), or run with Nix (`nix run github:conao3/lean-leansplice -- ...`, `x86_64-linux` and `aarch64-darwin`):

```sh
leansplice diff old.txt new.txt > change.patch
leansplice apply change.patch old.txt > result.txt
leansplice apply --check change.patch old.txt
leansplice diff -U0 --label a/app.conf --label b/app.conf old.txt new.txt
leansplice apply - old.txt < change.patch
leansplice apply --multi changes.patch old-a.txt old-b.txt
leansplice apply --multi --check --relocate 3 changes.patch old-a.txt old-b.txt
leansplice merge base.txt ours.txt theirs.txt > merged.txt
```

- `apply`: Reads explicit source files and writes only to stdout. Rejected patches print a diagnostic to stderr and exit nonzero without partial output. `--check` validates without printing.
- `--multi`: Supply one source file per patch section in order (empty file for creation). Validates all sections atomically and prints a JSON array of result strings (deletions as `""`, empty batch as `[]`).
- `--relocate N`: Prefers exact offset; otherwise searches up to `N` lines in either direction excluding consumed lines. All context/removed lines and final LF status must match; ambiguous matches error. Default radius is `0`.
- `merge`: Groups overlapping edits from two zero-context diffs against `base`. Clean merges exit `0`; conflicts emit `<<<<<<< ours`, `=======`, `>>>>>>> theirs` markers and exit `1`.
- `diff` options: `-U N` / `--unified=N` (default `3`; Git requires `git apply --unidiff-zero` for `-U 0`), `--label LABEL` (defaults `a/file` and `b/file`; `/dev/null` for empty creation/deletion).
- Exit status: `0` success (including `diff` on differing inputs), `1` conflict/patch/label/I/O error, `2` invalid arguments. Handles 100,000-line files within the default 8 MB stack.

## Lean API (`import Leansplice`)

- Types: `Patch` (`.empty` or `.file header hunks`), `FileHeader`, `Hunk`, `LineRange`, `Edit`, `EditKind`, `TextLine`, `Error` (`.parse line msg`, `.apply hunk msg`, `.file msg`).
- Core functions: `parse`, `render`, `apply`, `check`, `parseMany`, `applyMany files sources (radius := 0)`, `applyRelocated patch source radius`, `merge base ours theirs` -> `MergeResult { text, conflicts }`.
- Diff generation: `diff` (compile-time checked `FileLabel`), `diff?` (runtime `String` labels accepting `/dev/null`), `FileLabel.ofString?`, `Patch.validate`.

## Proofs (`import Leansplice.Proofs`)

All theorems depend only on Lean's standard library axioms:

| Theorem | Statement |
| --- | --- |
| `merge_base_left`, `merge_base_right`, `merge_same` | An unchanged side accepts the other side; identical sides merge cleanly |
| `mergeRegion_conflict_iff` | A region conflicts iff both sides differ from base and each other |
| `mergePlan_projects`, `merge_clean_sound` | Regions reconstruct all inputs; clean merge concatenates only agreed or unilateral changes |
| `apply_diff` | `apply (diff source target ...) source = .ok target` for all texts, labels, and context counts |
| `validate_diff` | `(diff source target ...).validate = .ok ()` |
| `apply_diff?` | Patches from `diff?` are valid and transform source into target |
| `Internal.joinText_splitText` | Splitting into lines and joining recovers the exact text |
| `LineRange.offset_atOffset`, `LineRange.atOffset_offset` | Line ranges and offsets convert both ways |
| `check_eq_apply_map` | `check` succeeds or fails with the exact same error as `apply` |

## Supported Patches

- `---` and `+++` headers, unified hunks, and optional Git text preludes for regular file modes (`100644`, `100755`). Regular mode changes do not block text application. Tab-separated timestamps after labels are stripped; labels are never used to look up files.
- Patch headers/markers require LF endings; CRs inside hunk content are preserved verbatim. `\ No newline at end of file` is supported on parse and render. Creation/deletion patches require `/dev/null` with `0,0` hunk ranges (including Git header-only empty-blob patches).
- Out of scope: binary, rename/copy, submodule, symlink, mode-only patches, `git format-patch` headers/trailers, CRLF patch headers, and Git C-escaped path unquoting.

## Diff Benchmark

Measured as median of 5 CLI runs on x86-64 Linux (including file reads, rendering, and apply verification):

| Input | Input lines | leansplice (M lines/s) | git (M lines/s) | leansplice changed | git changed |
| --- | ---: | ---: | ---: | ---: | ---: |
| `typescript.js` 5.7.3 to 5.8.3 | 397,788 | 0.75 | 3.31 | 1,628 | 1,628 |
| `typescript.js` 5.8.3 to 5.9.3 | 399,396 | 0.69 | 3.25 | 17,146 | 17,152 |
| `lib.dom.d.ts` 5.8.3 to 5.9.3 | 69,039 | 0.78 | 1.73 | 19,401 | 19,465 |

Diff generation trims common edges, uses Myers' shortest edit script up to 64 edits, and falls back to patience-style unique-line anchoring for larger blocks. Run `nix develop --command make bench` to reproduce.
