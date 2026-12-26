# Development

## Architecture

- `Leansplice.lean` is the dependency-free pure library: patch types, structural
  validation (`Patch.validate`), parsing, rendering, strict application, dry-run
  checking, and diff generation. It must never read or write files.
- `Leansplice/Proofs.lean` holds the theorems about the library. Definitions that
  the proofs or the audit need are in `Leansplice.Internal`; they are not part of
  the supported API.
- The matcher in `diff` is untrusted: `ScriptState.keep` ignores pairs that go back
  or join unequal lines, so a matcher change needs no proof change.
- `Main.lean` is the CLI wrapper. Patch header paths are treated purely as
  labels, never as filesystem destinations; the CLI takes explicit input paths
  (or `-` for at most one stdin stream) and writes output only to stdout.
- The CLI keeps the POSIX-style syntax and exit statuses (0, 1, 2) of `diff` and
  `patch`, because its main use is in pipelines with `git diff` and `git apply`.
  This is a deliberate exception to the AWS CLI style of other projects.
- `version` in `Main.lean` and `lakefile.toml` must agree;
  `scripts/git-differential.sh` checks it. The `rev` in `README.md` names the
  release tag for that version.

## Verification Boundaries

- Formal proofs: `check_eq_apply_map` in `Leansplice.lean`, and in
  `Leansplice/Proofs.lean` `apply_diff`, `validate_diff`, and `apply_diff?` (a
  generated patch is valid and gives the target), `joinText_splitText`, and the
  `LineRange` offset round trips. `parse (render p) = .ok p` is tested, not proved.
- `leankeel.toml` denies all six proof-hygiene rules. `flake.nix` builds the
  adapter of leankeel with the Lean version of this repository, and exempts the
  `ctorIdx` functions that Lean itself implements with `implemented_by`.
- `audit/` is a separate Lake package that runs leanassay, so the library keeps no
  dependencies. `audit/Model/` states the theorems over small generated texts. An
  `untested` mutant in its output still gives correct patches but larger ones, or
  different windows; the theorems do not constrain patch size.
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
  default 8 MB stack without raising `ulimit -s`.

## Toolchain, Commands, and CI

- `flake.nix` fetches upstream Lean release archives directly for `x86_64-linux`
  and `aarch64-darwin`. When updating Lean, update `lean-toolchain` together
  with the version key and both platform `sha256` hashes in `flake.nix`, and
  `audit/lean-toolchain` with the `plausible` revision in `audit/lakefile.toml`,
  then run `lake -d audit update --keep-toolchain`.
- `Makefile` targets:
  - `make build`: runs `lake build --wfail` for the library and CLI.
  - `make lint`: runs `leankeel` on the library, proofs, CLI, and tests.
  - `make check`: runs `make lint`, builds and runs the tests, and runs
    `scripts/git-differential.sh`.
  - `make audit`: runs the leanassay mutation audit in `audit/`.
  - `make bench`: runs `scripts/bench.sh`, which downloads SHA-256-checked
    TypeScript releases to `~/.cache/leansplice-bench` (pass
    `BASELINE=/path/to/leansplice` to compare builds, and
    `SVG=docs/assets/benchmark.svg` to redraw the chart in `README.md`).
- Nix and CI verification:
  - `nix fmt` formats Nix files; `nix fmt -- --ci` and `nix flake check` enforce
    formatting without changes.
  - `nix develop --command make check` and `nix develop --command make audit` run
    the full verification suite.
  - `nix build --no-link` builds the distributable package with `--wfail`, runs
    `.lake/build/bin/tests` in `checkPhase`, and runs `leansplice --help` in
    `installCheckPhase`.
  - `.github/workflows/ci.yml` runs on `ubuntu-latest` for pushes and pull
    requests; `.github/workflows/ci-macos.yml` runs on `macos-latest` on schedule
    and manual dispatch. Pinned GitHub Action revisions are tracked in
    `.github/workflows/actions.lock` (managed with `gh actions-lock`).
