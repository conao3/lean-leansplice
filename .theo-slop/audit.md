# Stage 1 audit

Base 09d0c9bd477f0a3438f8cd436bb9e4600c0a3433. Five runs of both suites
passed. Each native run exercised 717 named assertions. Each shell run
included 34 differential cases plus CLI checks. See baseline.json for
counting rules and timings. Findings await independent review.

## A1. A validated creation can split into two files

This probe reproduced the failure with Lean 4.37.1 after importing
Leansplice and opening its namespace. Run inside an IO do block.

```lean
let hdr : FileHeader := ⟨"/dev/null","b/x",#["diff --git a/x b/x","new file mode 100644","index 0000..e69d"]⟩
let p := Patch.file hdr #[⟨⟨0,0⟩,⟨1,1⟩,none,#[⟨.add,⟨"x",true⟩⟩]⟩]
IO.println (repr p.validate)
IO.println (repr (parse (render p)))
IO.println (repr ((parseMany (render p)).map Array.size))
```

Validation succeeds. The single parser reports multiple files at line 4.
The batch parser returns size 2, changing source arity. The index is
synthetic. The library checks its syntax and does not verify object data.
An abbreviated empty-blob prefix triggers an early return before the
explicit file headers. This also describes a legitimate empty Git section
followed by plain text (Tests.lean:113). Preserve that case when deciding
whether to reject ambiguous constructed patches or refine parsing.

## A2. Short random cases mostly exercise deletions

Replay Tests.lean:534-543 with s = 42 and step(s) = (1664525*s + 1013904223)
mod 2^32. For each of 60 iterations take a = s mod 32, advance a steps,
take b = s mod 32, then advance b+1 steps. The first pairs are (10,20)
and (23,16). All remaining 58 are (31,0). Text and context still vary.
Sample sizes from independent higher bits and check the distribution.
Keep the assertions. The next 60 cases use a different modulus.

## A3. Creation and deletion rules have two implementations

The parser at Leansplice.lean:269-273 and validateFileHunk at 476-481
both call validateHunk and then check the two missing-side ranges in
the same order. Share the string-valued validation and retain each
caller's error mapping. Both entry points still need validation.

## Purge review

No dead public entry point or wholly duplicate test identified. Unit
comparisons after unwrap still detect failures. The identical-input
branch in the shell helper is reachable for future fixtures. No sleep
calls found in tracked Lean or shell files. No victim sleeps flagged.
