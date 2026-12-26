# Stage 1 audit

Base `09d0c9bd477f0a3438f8cd436bb9e4600c0a3433`. All five findings await independent review. No implementation or test changes.

## A1. A validated creation splits on reparse

A constructed patch can combine an empty-blob Git prelude with nonempty hunks. Validation accepts the object and application to empty text produces one line. The exact rendering follows, including a final LF.

```diff
diff --git a/x b/x
new file mode 100644
index 0000000..e69de29
--- /dev/null
+++ b/x
@@ -0,0 +1 @@
+x
```

In a Lean replay, `parse` rejected line 4 and `parseMany` returned two sections. This changes the required number of sources. The bytes also represent a legitimate empty Git section followed by a plain creation. Consider rejecting that combination when validating constructed single patches. Keep the batch boundary tested at Tests.lean line 113. This example uses synthetic inconsistent metadata and establishes no failure on ordinary generated diffs.

## A2 and A5. Deterministic coverage gaps

The Lean generator produces 58 consecutive 31-to-zero line pairs in the small group. Both the Lean and shell generators choose lengths from low bits and advance the same state per line. All generated nonempty texts end in LF. Fixed newline fixtures remain valuable. None of the 34 differential pairs exercises the helper's identical-input branch. See audit.json for seeds and replay steps.

## A3. Creation and deletion rules have two implementations

The parser at Leansplice.lean:269-273 and validateFileHunk at 476-481
both call validateHunk and then check the two missing-side ranges in
the same order. Share the string-valued validation and retain each
caller's error mapping. Both entry points still need validation.

## A4. Repeated header checks

For plain patches the parser checks the old header for CR three times. Consolidation should preserve error locations and the separate new-header check.

## Test disposition

Five repetitions passed with no observed flakes. Median combined wall time was 6.359 s. See baseline.json for count definitions. No safe purge identified. Unit comparisons after unwrap still check success, and strict versus dry-run checks exercise different public calls. No sleep calls found in Lean or shell tests. No victim delays flagged.

The API snapshot includes public declarations, proof statements and native CLI help. The performance and CI measurements are separate from these five findings.

The combined audit retains A1-A3 from 32e7d24. A4 and A5 extend that review. The primary timings are from bde9f41. The independent baseline and relocation measurements remain separate.
