# Development

## Architecture

- `Leansplice.lean` is the dependency-free pure library: patch types, structural
  validation (`Patch.validate`), parsing, rendering, strict application, dry-run
  checking, and diff generation. It must never read or write files.
- `Main.lean` is the CLI wrapper. Patch header paths are treated purely as
  labels, never as filesystem destinations; the CLI takes explicit input paths
  (or `-` for at most one stdin stream) and writes output only to stdout.

## Verification Boundaries

- Formal proof in `Leansplice.lean`: `check_eq_apply_map` proves that `check`
  succeeds or reports the exact same `Error` as `apply`.
- Deterministic and randomized library tests in `Tests.lean`: verify parser
  rejection lines and diagnostic reasons, `Patch.validate` invariants, strict
  coordinate and LF/CR mismatch diagnostics, Myers edit-distance boundaries
  (distances 63, 64, 65, and 66), and `parse`/`render`/`diff`/`apply` round-trips.
- CLI and Git interoperability tests in `scripts/git-differential.sh`: check
  bidirectional compatibility with `git diff` and `git apply` (including SHA-1
  and SHA-256 empty-blob headers and randomized inputs), CLI argument errors,
  broken-pipe and `/dev/full` stdout write failures, and 100,000-line execution
  under the default 8 MB stack limit.
- Stack usage: `leansplice` runs 100,000-line diffs and applications within the
  default 8 MB stack without raising `ulimit -s`. `scripts/bench.sh` raises the
  soft stack limit only inside a subshell when invoking an optional historical
  `BASELINE` binary (such as `65aa67d`).

## Toolchain, Commands, and CI

- `flake.nix` fetches upstream Lean release archives directly for `x86_64-linux`
  and `aarch64-darwin`. When updating Lean, update `lean-toolchain` together
  with the version key and both platform `sha256` hashes in `flake.nix`.
- `Makefile` targets:
  - `make build`: runs `lake build --wfail` for the library and CLI.
  - `make audit`: builds `tests` with `lake build --wfail tests` and checks that
    no `sorry`, `admit`, or `sorryAx` placeholders appear in Lean sources.
  - `make check`: runs `make audit`, `lake test`, and `scripts/git-differential.sh`.
  - `make bench`: runs `scripts/bench.sh` (pass `BASELINE=/path/to/leansplice`
    for before/after comparisons).
- Nix and CI verification:
  - `nix fmt` formats Nix files; `nix fmt -- --ci` and `nix flake check` enforce
    formatting without changes.
  - `nix develop --command make check` runs the full verification suite.
  - `nix build --no-link` builds the distributable package with `--wfail`, runs
    `lake test` in `checkPhase`, and runs `leansplice --help` in
    `installCheckPhase`.
  - `.github/workflows/ci.yml` runs on `ubuntu-latest` for pushes and pull
    requests; `.github/workflows/ci-macos.yml` runs on `macos-latest` on schedule
    and manual dispatch. Pinned GitHub Action revisions are tracked in
    `.github/workflows/actions.lock` (managed with `gh actions-lock`).
