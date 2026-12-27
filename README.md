<p align="center">
  <img src="docs/assets/banner.png" alt="leansplice: unified diffs for Lean 4" width="880">
</p>

<p align="center"><strong>Unified diffs and three-way text merges in Lean 4</strong></p>

<p align="center">
  <a href="https://github.com/conao3/lean-leansplice/actions/workflows/ci.yml"><img src="https://github.com/conao3/lean-leansplice/actions/workflows/ci.yml/badge.svg?branch=master" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/conao3/lean-leansplice" alt="License: Apache-2.0"></a>
  <a href="lean-toolchain"><img src="https://img.shields.io/badge/Lean-v4.37.1-blue" alt="Lean v4.37.1"></a>
  <a href="https://github.com/conao3/lean-leansplice/stargazers"><img src="https://img.shields.io/github/stars/conao3/lean-leansplice?style=flat" alt="GitHub stars"></a>
</p>

<p align="center">
  <a href="#quick-start">Quick start</a> |
  <a href="#lean-library">Lean library</a> |
  <a href="#key-capabilities">Capabilities</a> |
  <a href="#documentation">Docs</a> |
  <a href="#development">Development</a>
</p>

# leansplice

Traditional patch tools guess: when a hunk misses its line numbers, `patch` silently shifts it nearby, and patch headers decide which files get overwritten. `leansplice` is a zero-dependency Lean 4 library and CLI that applies unified diffs strictly at their exact coordinates (or rejects them without partial output), reads only explicit file arguments, writes only to stdout, and comes with Lean proofs that applying any generated diff yields the exact target text.

## Quick start

Run with Nix (`x86_64-linux` and `aarch64-darwin`), or clone and run `lake build`:

```sh
nix run github:conao3/lean-leansplice -- apply change.patch old.txt
```

**Before:** `old.txt` shifted down by 1 line (`moved.txt`) vs. `change.patch` targeting line 2:

```console
$ patch moved.txt change.patch
patching file moved.txt
Hunk #1 succeeded at 2 (offset 1 line).

$ leansplice apply change.patch moved.txt
leansplice: hunk 1: source line 1 does not match
```

**After:** on exact coordinates (`old.txt`), `leansplice` prints the patched text to stdout; opt into bounded search with `--relocate N`, validate without output via `--check`, apply multi-file patches atomically with `--multi`, or run a three-way merge:

```sh
leansplice diff old.txt new.txt > change.patch
leansplice apply --relocate 1 change.patch moved.txt
leansplice apply --multi changes.patch old-a.txt old-b.txt
leansplice merge base.txt ours.txt theirs.txt > merged.txt
```

## Lean library

Add `leansplice` (Lean 4.37.1) to `lakefile.toml`:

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

## Key capabilities

- **Proved diff & merge core (`Leansplice.Proofs`)**: Proves `apply_diff`, `validate_diff`, `apply_diff?`, `check_eq_apply_map`, `mergeRegion_conflict_iff`, and `merge_clean_sound` using only standard Lean axioms.
- **Strict by default, opt-in relocation**: Verifies hunk coordinates, context/removed lines, and final LF status; `--relocate N` searches unambiguously within `N` lines.
- **Atomic multi-file apply & three-way merge**: `--multi` validates every patch section before printing a JSON array of results; `merge` combines disjoint edits and emits conflict markers on overlap.
- **Fast on large files**: Diffs 400k-line TypeScript releases at ~0.7M lines/s within the default 8 MB stack limit.

![Diff throughput of leansplice and git in million input lines per second](docs/assets/benchmark.svg)

## Documentation

- [Reference guide](docs/reference.md): Full CLI flags & exit codes, `Leansplice` API list, proof table, supported Git/unified patch rules, and benchmark breakdown.

## Development

```sh
nix fmt -- --ci
nix develop --command make check   # lake build --wfail, leankeel, lake test, git diff/apply interop
nix develop --command make audit   # leanassay mutation audit
nix build --no-link
```

## License

[Apache-2.0](LICENSE)
