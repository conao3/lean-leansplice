# Independent disproof at 3c0cd29acaea7d72aab4d6659916d39fd67bfceb

Of five audit findings, three survived, two were disproved and none were vetoed. The separate CI and relocation notes yielded two verified local wins. No Actions lock update is needed.

I compared the pin with 09d0c9bd477f0a3438f8cd436bb9e4600c0a3433. Only the six audit files differed. I used a temporary copy with the SHA-256-verified Lean 4.37.1 Linux release. The baseline warning-fatal builds, native suite and Git differential checks ran there. The checkout retains every public declaration, proof, CLI option and test in the baseline. No external consumer changes are assumed.

No sleep or delay calls surfaced in tracked tests or scripts. Stage 1 proposed no test removals. Preserve all tests and failure-path synchronization. No victim-sleep veto applies.

## Audit findings

### A1 (survived) A validated patch changes section count

README.md:211 recommends validation before rendering. In Lean, I kept the hunks of diff? "" "x\n" "/dev/null" "b/x" and added the three Git lines from Tests.lean:110. Validation succeeded and apply returned "x\n". Rendering emitted the prelude and labels. parse failed at line 4 and parseMany returned two sections. Leansplice.lean:500-512 checks the empty-blob case only for zero hunks, while lines 359-362 consume that prelude before reading labels. This breaks single-file use and changes applyMany source arity (Main.lean:159-180). Limit any fix to inconsistent constructed metadata. Preserve the legitimate batch boundary at Tests.lean:113 and generated patches with empty preludes (Proofs.lean:826).

### A2 (survived) The Lean generator collapses to deletions

Running Tests.lean:87-98 with the loop at 534-543 gave (10,20), (23,16), then 58 consecutive (31,0) lengths. The line contents and context still vary. Each step flips parity and the even size modulus makes the step count match starting parity. All 240 final states were even. All 182 nonempty texts ended in LF. The fixed matrix at 482-489 covers both states, but the seeded loop cannot. Keep all cases and test generator coverage explicitly.

### A3 (disproved) Both missing-side checks have live callers

The predicates match, but parseHunks reports the patch line (269-273) and validateHunks reports a hunk number for constructed values (476-490). applyFile invokes validation at 582. Tests.lean:234-241 depends on parser diagnostics and Leansplice/Proofs.lean:642-685 unfolds validateFileHunk. No disagreement or dead branch surfaced. Extracting a shared helper alone is low-value churn.

### A4 (disproved) Repeated CR scans do not justify changing label handling

For plain headers the same old line reaches Leansplice.lean:319,370,382. The first check also covers initial Git diagnostics, the second covers the post-prelude position, and readLabel checks both labels at 388-389. Only its old-label check is redundant on that path. Tests.lean:243-254 requires precise CR errors. No incorrect result or measured 1.5x improvement supports splitting this shared check.

### A5 (survived) The shell generator misses unterminated inputs

Replaying scripts/git-differential.sh:60-103 with a counting check yielded 40 LF-terminated random blobs. Length frequencies were 7 (7), 15 (15), 20 (1), 23 (17). The same parity coupling as A2 applies after each size draw. None of 34 pairs entered the equality branch at 33-43. Fixed cases already vary LF and line 155 checks equal CLI inputs. Retain those tests. Exercise the full Git and empty-patch apply path with an identical pair and vary termination independently of length.

## Separate CI and relocation claims

### CI1 (disproved) Cancel superseded pull requests

ci.yml has separate Linux check and audit jobs. Only ci-macos.yml groups runs. The 6.341 s median measures a completed local differential step. No observed overlap or cancellation timing establishes saved runner time.

### CI2 (disproved) Cache Lake output

The 9.919 s difference compares local clean and warm builds. Neither workflow measures remote hits or transfer costs. The isolated Nix package also builds and checks separately. No verified net saving justifies a cache action or lock change.

### CI3 (survived) Launch the built test driver directly

lakefile.toml selects tests and Tests.lean:152 runs the suite without arguments. Both Makefile and flake.nix:143-144 build it with --wfail first. Six alternating pairs passed. Median invocation fell from 192.92 ms to 49.11 ms (3.93x). This saves about 144 ms per local call. Preserve the warning-fatal build, differential checks and isolated package tests. No hosted job speedup is inferred.

### P1 (survived) Skip impossible relocation slices

At Leansplice.lean:893-912 the bounds checks make first-line access safe for nonempty old sides. Keep the empty-side bypass and full comparison including termination on first-line hits. Exact preference, ambiguity detection and cursor limits remain intact for applyRelocated and applyMany. Tests.lean:122-134 passed with the guard. On the 10wh.md early-mismatch workload the median paired speedup was 7.505x and the slowest ratio was 6.218x. No gain established for shared prefixes or exact hits. Count both Stage 1 variants as one opportunity.

## Measurement scope

Times are subprocess wall milliseconds in baseline/candidate order with captured output. Execution alternated AB and BA. CI3 compares warm lake test with .lake/build/bin/tests. P1 uses the first-line guard and 40000-radius CLI fixture in 10wh.md after one excluded warmup pair. All 12 pairs exited zero with empty stderr and the expected 40000 other lines followed by ok, each LF-terminated.

Raw pairs are in disproof.json. Recomputing the two independent Stage 1 tables gave a 5.941x lower log-interval endpoint and a 6.467x third-smallest ratio respectively. Their workloads and implementations differ, so I kept them separate.
