# CI execution time

One measured opportunity applies to both ci.yml and ci-macos.yml.
Keep the warning-fatal test build and run .lake/build/bin/tests directly
after it at Makefile:14-15 and flake.nix:143-144. The current Lake
testDriver is that same executable with no arguments or dependencies.
Recheck this assumption if the driver changes.

On this Linux VM five warm lake test calls took 0.172657102, 0.163948157,
0.163647018, 0.166694919 and 0.154694064 seconds. Direct median from
baseline.json was 0.024062627 seconds. The difference of medians is
0.139885530 execution seconds per invocation, about 0.280 s per check job
when both phases run. These are local estimates with captured output,
excluding queue time. Hosted runner and macOS savings remain unmeasured.

All three jobs have 20-minute timeouts and none forces a single build
job. macOS cancels stale runs. Linux lacks concurrency cancellation.
Grouping by PR could avoid the remaining work on superseded runs.
For example, skipping an entire differential script saves a local median
7.729471347 s. Overlap frequency is unknown, so this is uncounted.

Neither workflow configures explicit Nix store persistence. The two
Linux jobs provision separately. Measure store hits and transfer cost
before adding a cache. Keep the isolated nix build package check,
which verifies packaging and installation beyond make check. No Nix
or hosted workflow timing was available. No action references change
and actions.lock needs no refresh.
