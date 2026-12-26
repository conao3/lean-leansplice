# CI execution time

Three opportunities. Times below are Linux VM measurements and conditional estimates in runner seconds. They exclude queue wait. Hosted Actions and Nix were unavailable for timing. Do not add the estimates together.

## 1. Cancel superseded pull request jobs

`ci.yml` lacks concurrency control. Group by workflow and pull request number and cancel stale PR runs. Use unique groups for master pushes. Both Linux jobs have 20-minute timeouts. The macOS workflow already cancels by ref and has a 20-minute timeout.

If cancellation takes effect just before the differential script, the median avoided work for that step is **6.341 s** per superseded run (five samples in baseline.json). With no overlap the saving is zero. No credit taken for the parallel mutation job, checkout, setup or packaging.

## 2. Reuse unchanged Lake builds

Neither workflow declares a project build cache. For the development shell, try caching `.lake/build` keyed by OS, architecture, toolchain, flake lock, Lake configuration and manifest, and Lean sources. Preserve both --wfail invocations. Measure restore and save cost before adoption. Adding actions/cache would require refreshing actions.lock. This audit changes no action references.

Timed the two Makefile build commands in sequence, with a clean build then three unchanged warm sequences. Seconds from subprocess wall clocks follow.

| Command | Clean | Warm 1 | Warm 2 | Warm 3 |
| --- | ---: | ---: | ---: | ---: |
| lake build --wfail | 7.007322101 | 0.142772210 | 0.131988323 | 0.135734932 |
| lake build --wfail tests | 3.180491028 | 0.139942146 | 0.134026409 | 0.133295710 |

Clean 10.187813129 s less median warm total 0.269030642 s gives **9.919 s** gross per full hit before transfer costs. No savings assumed on misses or extrapolated to macOS.

## 3. Run the built test driver directly

After the warning-fatal test build, the configured testDriver is the native tests executable. The warm lake test median of 0.163664409 s minus the direct median of 0.020127134 s gives **0.143537275 s** per call. Running the executable directly in both Makefile and flake.nix could save about 0.287 s combined if both phases run. Review if the driver changes. Independent audit 32e7d24 measured 0.139885530 s per call.

## Other checks

No single-job cap in either workflow. The Nix package repeats the build and tests in isolation (flake.nix buildPhase and checkPhase) and checks installation. Retain that coverage. The Makefile separately enforces warnings and invokes lake test. Warm lake test took 0.193215220, 0.163664409 and 0.153721414 s. No second cold compile observed there.
