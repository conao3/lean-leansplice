import Leansplice

open Leansplice

def check [BEq α] [Repr α] (name : String) (actual expected : α) : IO Unit := do
  unless actual == expected do
    throw (IO.userError s!"{name}: expected {repr expected}, got {repr actual}")

def unwrap (result : Except Error α) : IO α :=
  match result with
  | .ok value => pure value
  | .error error => throw (IO.userError (toString error))

def hasSubstring (haystack needle : String) : Bool :=
  !needle.isEmpty && (haystack.splitOn needle).length > 1

def rejectFile [Repr α] (name : String) (reason : String) (result : Except Error α) : IO Unit := do
  match result with
  | .ok value => throw (IO.userError s!"{name}: expected a file error ({reason}), got {repr value}")
  | .error (.file message) =>
    unless hasSubstring message reason do
      throw (IO.userError s!"{name}: expected {repr reason}, got {message}")
  | .error error => throw (IO.userError s!"{name}: expected a file error, got {error}")

def reject [Repr α] (name : String) (expectedHunk : Nat) (reason : String)
    (result : Except Error α) : IO Unit := do
  match result with
  | .ok value =>
    throw (IO.userError
      s!"{name}: expected apply error at hunk {expectedHunk} ({reason}), got {repr value}")
  | .error (.parse line message) =>
    throw (IO.userError
      s!"{name}: expected apply error, got parse error at line {line}: {message}")
  | .error (.file message) =>
    throw (IO.userError s!"{name}: expected apply error, got file error: {message}")
  | .error (.apply hunk message) =>
    unless hunk == expectedHunk && hasSubstring message reason do
      throw (IO.userError
        s!"{name}: expected hunk {expectedHunk} containing {repr reason}, got hunk {hunk}: {message}")

def malformed (name : String) (expectedLine : Nat) (reason : String)
    (patch : String) : IO Unit := do
  match parse patch with
  | .ok value =>
    throw (IO.userError
      s!"{name}: expected parse error at line {expectedLine} ({reason}), got {repr value}")
  | .error (.apply hunk message) =>
    throw (IO.userError
      s!"{name}: expected parse error, got apply error at hunk {hunk}: {message}")
  | .error (.file message) =>
    throw (IO.userError s!"{name}: expected parse error, got file error: {message}")
  | .error (.parse line message) =>
    unless line == expectedLine && hasSubstring message reason do
      throw (IO.userError
        s!"{name}: expected line {expectedLine} containing {repr reason}, got line {line}: {message}")

def repeatedRecords (label : String) (count : Nat) : String := Id.run do
  let mut text := ""
  for i in [:count] do
    text := text ++ s!"{label} {i}\n---\n"
  return text

def interleavedChanges (replacements : Nat) (extraInsert : Bool := false) :
    String × String := Id.run do
  let mut source := ""
  let mut target := ""
  for i in [:replacements] do
    source := source ++ s!"old {i}\n"
    if extraInsert && i + 1 == replacements then
      target := target ++ "extra\n"
    target := target ++ s!"new {i}\n"
    if i + 1 < replacements then
      let anchor := s!"keep {i}\n"
      source := source ++ anchor
      target := target ++ anchor
  return (source, target)

def countContextPrefix (patch : Patch) (pref : String) : Nat :=
  match patch with
  | .empty => 0
  | .file _ hunks =>
    hunks.foldl (fun total hunk =>
      hunk.edits.foldl (fun count edit =>
        if edit.kind == .context && edit.line.text.startsWith pref then count + 1 else count)
      total) 0

def randomStep (seed : Nat) : Nat :=
  (1664525 * seed + 1013904223) % 4294967296

def randomText (seed size : Nat) : String × Nat := Id.run do
  let alphabet := #["alpha", "---", "", "é", "omega"]
  let mut seed := seed
  let mut text := ""
  for i in [:size] do
    seed := randomStep seed
    text := text ++ alphabet[(seed / 256) % alphabet.size]!
    if i + 1 < size || seed >>> 31 == 0 then text := text.push '\n'
  return (text, seed)

private def testMany : IO Unit := do
  let first := "--- a/x\n+++ b/x\n@@ -1 +1 @@\n--- old\n+++ new\n"
  let second := "--- a/y\n+++ b/y\n@@ -1 +1 @@\n-y\n+z\n"
  let git := "diff --git a/y b/y\n"
  for text in [first ++ second, first ++ git ++ second] do
    let files ← unwrap (parseMany text)
    check "header-like edits" (← unwrap (applyMany files #["-- old\n", "y\n"]))
      #["++ new\n", "z\n"]
    rejectFile "atomic failure" "file 2: hunk 1" (applyMany files #["-- old\n", "wrong\n"])
    rejectFile "arity" "expected 2" (applyMany files #["y\n"])
  let emptyGit := "diff --git a/x b/x\nnew file mode 100644\nindex 0000000..e69de29\n"
  let files ← unwrap (parseMany (emptyGit ++ git ++ second))
  check "header-only Git section" (← unwrap (applyMany files #["", "y\n"])) #["", "z\n"]
  check "empty Git followed by plain" (← unwrap (parseMany (emptyGit ++ second))).size 2
  match parseMany ("--- a/x\n+++ b/x\n" ++ git ++ second) with
  | .error (.parse 2 _) => pure ()
  | _ => throw (IO.userError "missing hunk should identify the incomplete section")
  check "empty batch" (← unwrap (applyMany (← unwrap (parseMany "")) #[])) #[]
  match parseMany (first ++ "--- bad\nwrong\n") with
  | .error (.parse 7 _) => pure ()
  | _ => throw (IO.userError "expected global error at line 7")

private def testRelocation : IO Unit := do
  let p := diff "a\nx\n" "a\ny\n" (context := 0)
  check "earlier" (← unwrap (applyRelocated p "x\n" 1)) "y\n"
  check "later" (← unwrap (applyRelocated p "a\nb\nx\n" 1)) "a\nb\ny\n"
  check "prefer exact" (← unwrap (applyRelocated p "x\nx\n" 1)) "x\ny\n"
  reject "ambiguous" 1 "lines 1 and 3" (applyRelocated p "x\na\nx\n" 1)
  reject "radius" 1 "no matching" (applyRelocated p "a\nb\nc\nx\n" 1)
  reject "LF matters" 1 "no matching" (applyRelocated p "x" 2)
  let two := diff "a\nb\nc\n" "A\nextra\nb\nC\n" (context := 0)
  check "shift plus growth" (← unwrap (applyRelocated two "0\na\nb\nc\n" 1))
    "0\nA\nextra\nb\nC\n"
  let bad ← unwrap (parse "--- a\n+++ b\n@@ -1 +2 @@\n-x\n+y\n")
  reject "invalid coordinates" 1 "inconsistent" (applyRelocated bad "a\nx\n" 1)

private def testMerge : IO Unit := do
  check "adjacent" (merge "a\nb\n" "A\nb\n" "a\nB\n") ⟨"A\nB\n", 0⟩
  check "insert and delete" (merge "a\nb\nc" "a\nx\nb\nc" "a\nb\n") ⟨"a\nx\nb\n", 0⟩
  check "shared change" (merge "a\nb\nc" "A\nb\nC" "A\nb\nc") ⟨"A\nb\nC", 0⟩
  check "agreement" (merge "" "x" "x") ⟨"x", 0⟩
  check "empty side" (merge "x" "" "x") ⟨"", 0⟩
  check "simultaneous insertions" (merge "" "a" "b")
    ⟨"<<<<<<< ours\na\n=======\nb\n>>>>>>> theirs\n", 1⟩
  check "delete versus modify" (merge "a\nb\nc" "a\nc" "a\nB\nc")
    ⟨"a\n<<<<<<< ours\n=======\nB\n>>>>>>> theirs\nc", 1⟩
  check "transitive overlap" (merge "a\nb\nc\n" "A\nb\nC\n" "X\n")
    ⟨"<<<<<<< ours\nA\nb\nC\n=======\nX\n>>>>>>> theirs\n", 1⟩
  check "removed final LF versus append" (merge "x\n" "x" "x\ny\n")
    ⟨"<<<<<<< ours\nx\n=======\nx\ny\n>>>>>>> theirs\n", 1⟩
  check "two conflicts" (merge "a\nb\nc" "A\nb\nC" "X\nb\nZ").conflicts 2

def main : IO Unit := do
  testMany
  testRelocation
  testMerge
  let headers := "--- a/file\n+++ b/file\n"
  let replacement := headers ++ "@@ -1 +1 @@ title\n-old\n+new\n"
  let patch ← unwrap (parse replacement)
  check "parsed patch validates" (← unwrap patch.validate) ()
  check "empty patch validates" (← unwrap Patch.empty.validate) ()
  check "render golden" (render patch) replacement
  check "exact application" (← unwrap (apply patch "old\n")) "new\n"
  let gitHeader := "diff --git a/file b/file\n"
  let modes := "old mode 100644\nnew mode 100755\n"
  let index := "index 3367afd..3e75765\n"
  let modeChange ← unwrap (parse (gitHeader ++ modes ++ index ++ replacement))
  check "mode metadata does not block text application"
    (← unwrap (apply modeChange "old\n")) "new\n"
  check "render omits mode changes" (render modeChange) (gitHeader ++ index ++ replacement)
  let indexWithMode := "index 3367afd..3e75765 100644\n"
  let threeFieldIndex ← unwrap (parse (gitHeader ++ indexWithMode ++ replacement))
  check "three-field Git index validates" (← unwrap threeFieldIndex.validate) ()
  check "three-field Git index round trips" (render threeFieldIndex)
    (gitHeader ++ indexWithMode ++ replacement)
  check "three-field Git index applies" (← unwrap (apply threeFieldIndex "old\n")) "new\n"
  malformed "mode-only patch" 3 "mode-only patches are not supported" (gitHeader ++ modes)
  let emptyCreation := gitHeader ++ "new file mode 100644\nindex 0000000..e69de29b\n"
  let emptyDeletion := gitHeader ++ "deleted file mode 100755\nindex 473a0f4..0000000\n"
  for (name, text, reason) in [
    ("empty creation", emptyCreation, "creation patch requires empty source"),
    ("empty deletion", emptyDeletion, "deletion patch must produce empty text")
  ] do
    let emptyPatch ← unwrap (parse text)
    let .file header _ := emptyPatch | throw (IO.userError "expected empty Git file patch")
    let (source, target) := if header.oldFile == "/dev/null" then ("", "x\n") else ("x\n", "")
    let .file _ hunks ← unwrap (diff? source target header.oldFile header.newFile)
      | throw (IO.userError "expected a nonempty diff")
    let inconsistent := Patch.file header hunks
    rejectFile s!"{name} with hunks" "cannot contain hunks" inconsistent.validate
    rejectFile s!"{name} with hunks cannot apply" "cannot contain hunks" (apply inconsistent source)
    check s!"{name} validates" (← unwrap emptyPatch.validate) ()
    check s!"{name} preserves Git metadata" (render emptyPatch) text
    check s!"{name} applies to empty text" (← unwrap (apply emptyPatch "")) ""
    check s!"{name} passes a dry run" (← unwrap (Leansplice.check emptyPatch "")) ()
    rejectFile s!"{name} cannot discard existing text" reason (apply emptyPatch "\n")
    rejectFile s!"{name} dry run rejects existing text" reason (Leansplice.check emptyPatch "\n")
  let .file emptyCreateHeader _ ← unwrap (parse emptyCreation)
    | throw (IO.userError "expected file patch for empty creation")
  let renamedEmptyCreate := Patch.file { emptyCreateHeader with newFile := "b/custom.txt" } #[]
  check "custom placeholder label on empty Git patch validates"
    (← unwrap renamedEmptyCreate.validate) ()
  check "custom placeholder label on empty Git patch renders"
    (render renamedEmptyCreate) emptyCreation
  check "custom placeholder label on empty Git patch applies"
    (← unwrap (apply renamedEmptyCreate "")) ""
  malformed "missing empty blob index" 2 "expected a --- file header"
    (gitHeader ++ "new file mode 100644\n")
  malformed "wrong empty blob index" 3 "empty blob"
    (gitHeader ++ "new file mode 100644\nindex 0000000..3367afd\n")
  malformed "nonzero missing object ID" 3 "empty blob"
    (gitHeader ++ "new file mode 100644\nindex 3367afd..e69de29\n")
  malformed "zero hash longer than empty blob prefix" 3 "empty blob"
    (gitHeader ++
      "new file mode 100644\nindex 0000000000000000000000000000000000000000..e69de29\n")
  malformed "empty symbolic link is not a regular file" 2 "unsupported Git file mode"
    (gitHeader ++ "new file mode 120000\nindex 0000000..e69de29\n")
  malformed "nonempty symbolic link patch" 2 "unsupported Git file mode"
    (gitHeader ++ "new file mode 120000\nindex 0000000..3367afd\n--- /dev/null\n+++ b/link\n" ++
      "@@ -0,0 +1 @@\n+target\n")
  malformed "gitlink deletion patch" 2 "unsupported Git file mode"
    (gitHeader ++ "deleted file mode 160000\nindex 3367afd..0000000\n--- a/sub\n+++ /dev/null\n" ++
      "@@ -1 +0,0 @@\n-Subproject commit 3367afd\n")
  malformed "mode change to symbolic link" 3 "unsupported Git file mode"
    (gitHeader ++ "old mode 100644\nnew mode 120000\n" ++ replacement)
  malformed "orphan old mode" 3 "expected new mode after old mode"
    (gitHeader ++ "old mode 100644\n" ++ replacement)
  malformed "orphan new mode" 2 "unexpected new mode without old mode"
    (gitHeader ++ "new mode 100755\n" ++ replacement)
  malformed "non-regular mode in index line" 2 "unsupported Git file mode"
    (gitHeader ++ "index 3367afd..3e75765 120000\n" ++ replacement)
  malformed "diff --git without paths" 1 "malformed diff --git header"
    ("diff --git \n" ++ replacement)
  malformed "new file mode contradicting non-null old header" 4
    "new file mode requires --- /dev/null"
    (gitHeader ++ "new file mode 100644\nindex 0000000..3367afd\n" ++ replacement)
  malformed "deleted file mode contradicting non-null new header" 5
    "deleted file mode requires +++ /dev/null"
    (gitHeader ++ "deleted file mode 100644\nindex 3367afd..0000000\n" ++ replacement)
  malformed "both file headers /dev/null" 2 "cannot both be /dev/null"
    ("--- /dev/null\n+++ /dev/null\n@@ -0,0 +1 @@\n+x\n")
  malformed "creation patch with nonzero old count" 3
    "creation patch hunk must have old range 0,0"
    ("--- /dev/null\n+++ b/file\n@@ -1 +1 @@\n-x\n+y\n")
  malformed "creation patch with nonzero old start" 3
    "creation patch hunk must have old range 0,0"
    ("--- /dev/null\n+++ b/file\n@@ -1,0 +1 @@\n+y\n")
  malformed "deletion patch with nonzero new count" 3
    "deletion patch hunk must have new range 0,0"
    ("--- a/file\n+++ /dev/null\n@@ -1 +1 @@\n-x\n+y\n")
  malformed "CRLF creation patch cannot bypass /dev/null guard" 1
    "patch headers and markers must use LF line endings"
    "--- /dev/null\r\n+++ b/file\r\n@@ -0,0 +1 @@ init\r\n+x\r\n"
  malformed "CRLF deletion patch cannot bypass /dev/null guard" 1
    "patch headers and markers must use LF line endings"
    "--- a/file\r\n+++ /dev/null\r\n@@ -1 +0,0 @@ drop\r\n-x\r\n"
  malformed "CRLF hunk header with section title" 3
    "patch headers and markers must use LF line endings"
    (headers ++ "@@ -0,0 +1 @@ init\r\n+x\n")
  malformed "CRLF no-newline marker" 5
    "patch headers and markers must use LF line endings"
    (headers ++ "@@ -1 +1 @@\n-x\n\\ No newline at end of file\r\n+y\n")
  malformed "one-line truncated patch clamps line number to EOF" 1
    "expected a +++ file header" "--- a/file\n"
  malformed "underscore in range start" 3 "expected a unified hunk header"
    (headers ++ "@@ -1_0,1 +1_0,1 @@\n-x\n+y\n")
  malformed "underscore in range count" 3 "expected a unified hunk header"
    (headers ++ "@@ -1,1_0 +1,1_0 @@\n-x\n+y\n")
  rejectFile "a manually constructed hunkless patch still fails" "expected at least one hunk"
    (apply (.file ⟨"a/file", "b/file", #[]⟩ #[]) "")
  reject "no relocation" 1 "source line 1 does not match" (apply patch "other\nold\n")
  reject "wrong final LF" 1 "source line 1 does not match (differs only in final newline)"
    (apply patch "old")
  reject "trailing CR mismatch on LF patch" 1
    "source line 1 does not match (differs only in trailing CR)"
    (apply patch "old\r\n")
  let crlfContentPatch ← unwrap (parse (headers ++ "@@ -1 +1 @@\n-old\r\n+new\r\n"))
  reject "trailing CR mismatch on CRLF content patch" 1
    "source line 1 does not match (differs only in trailing CR)"
    (apply crlfContentPatch "old\n")
  let context ← unwrap (parse (headers ++ "@@ -1,2 +1,2 @@\n first\n-x\n+y\n"))
  reject "strict context" 1 "source line 1 does not match" (apply context "wrong\nx\n")
  let blankContext ← unwrap (parse (headers ++ "@@ -1,3 +1,3 @@\n\n-x\n+y\n\n"))
  check "bare blank context counts on both sides"
    (← unwrap (apply blankContext "\nx\n\n")) "\ny\n\n"
  check "render restores the blank context prefix" (render blankContext)
    (headers ++ "@@ -1,3 +1,3 @@\n \n-x\n+y\n \n")
  reject "bare blank context is checked" 1 "source line 1 does not match"
    (apply blankContext "unexpected\nx\n\n")
  let wrongNew ← unwrap (parse (headers ++ "@@ -1 +2 @@\n-x\n+y\n"))
  reject "strict target coordinate" 1 "expected offset 0, got 1" (apply wrongNew "x\n")
  let overlap ← unwrap (parse (headers ++ "@@ -1 +1 @@\n-x\n+y\n@@ -1 +1 @@\n-x\n+z\n"))
  reject "overlapping hunks" 2 "offset 0 precedes cursor 1" (apply overlap "x\n")
  let outOfOrder ← unwrap (parse (headers ++ "@@ -3 +3 @@\n-z\n+w\n@@ -1 +1 @@\n-x\n+y\n"))
  reject "out-of-order disjoint hunks" 2 "offset 0 precedes cursor 3"
    (apply outOfOrder "x\nmiddle\nz\n")
  let outOfBounds ← unwrap (parse (headers ++ "@@ -3,0 +4 @@\n+tail\n"))
  reject "insertion beyond the source" 1 "end 3 exceeds source length 1"
    (apply outOfBounds "x\n")
  reject "dry-run checks target coordinates" 1 "expected offset 0, got 1"
    (Leansplice.check wrongNew "x\n")
  let insertion ← unwrap (parse (headers ++ "@@ -1,0 +2 @@\n+middle\n"))
  check "empty range after first line"
    (← unwrap (apply insertion "first\nlast\n")) "first\nmiddle\nlast\n"
  reject "cannot insert after an unterminated line" 1
    "output has a line after an unterminated line" (apply insertion "first")
  let timestamp := "\t1970-01-01 00:00:00.000000000 +0000\n"
  let body := "@@ -1 +1 @@\n-x\n+y\n"
  let spaced ← unwrap (parse ("--- a/foo bar" ++ timestamp ++ "+++ b/foo bar" ++
    timestamp ++ body))
  check "render terminates spaced file labels with a tab" (render spaced)
    ("--- a/foo bar\t\n+++ b/foo bar\t\n" ++ body)
  check "spaced file labels round trip" (← unwrap (parse (render spaced))) spaced
  let creation := "@@ -0,0 +1 @@\n+created\n"
  let datedCreation ← unwrap (parse ("--- /dev/null" ++ timestamp ++ "+++ b/file" ++
    timestamp ++ creation))
  check "render strips header timestamps" (render datedCreation)
    ("--- /dev/null\n+++ b/file\n" ++ creation)
  check "creation with a timestamp" (← unwrap (apply datedCreation "")) "created\n"
  rejectFile "timestamped creation requires empty source"
    "a creation patch requires empty source text" (apply datedCreation "existing\n")
  let datedDeletion ← unwrap (parse ("--- a/file" ++ timestamp ++ "+++ /dev/null" ++
    timestamp ++ "@@ -1 +0,0 @@\n-x\n"))
  check "deletion with a timestamp" (← unwrap (apply datedDeletion "x\n")) ""
  rejectFile "timestamped deletion must leave empty output"
    "a deletion patch must produce empty text" (apply datedDeletion "x\ny\n")
  malformed "timestamp without a file label" 1 "expected a --- file header"
    ("--- " ++ timestamp ++ "+++ b/file\n" ++ creation)
  let marker := "\\ No newline at end of file\n"
  let withoutLF := headers ++ "@@ -1 +1 @@\n-é\n" ++ marker ++ "+文\n" ++ marker
  let patch ← unwrap (parse withoutLF)
  check "render both no-newline markers" (render patch) withoutLF
  check "apply preserves no-newline markers" (← unwrap (apply patch "é")) "文"
  reject "wrong source LF before a suffix" 1
    "source line 1 does not match (differs only in final newline)"
    (apply patch "é\nsuffix\n")
  let noFinalLF ← unwrap (parse (headers ++ "@@ -1 +1 @@\n-x\n+y\n" ++ marker))
  reject "unterminated output cannot precede unchanged suffix" 1
    "1 trailing source lines remain" (apply noFinalLF "x\nsuffix\n")
  malformed "truncated body" 3 "hunk body does not match its line counts"
    (headers ++ "@@ -1 +1 @@\n-x\n")
  malformed "extra body" 6 "expected a unified hunk header" (replacement ++ "+y\n")
  malformed "nonempty zero start" 3 "a nonempty range must start at line 1 or later"
    (headers ++ "@@ -0 +1 @@\n-x\n+y\n")
  malformed "missing hunk" 2 "expected at least one hunk" headers
  malformed "binary patch" 2 "binary patches are not supported"
    "diff --git a/file b/file\nGIT binary patch\n"
  malformed "binary files summary line" 1 "binary patches are not supported"
    "Binary files a/file and b/file differ\n"
  malformed "format-patch mail header" 1 "git format-patch headers are not supported"
    ("From 0123456789abcdef Mon Sep 17 00:00:00 2001\n" ++ replacement)
  malformed "format-patch signature trailer" 6 "git format-patch trailers are not supported"
    (replacement ++ "-- \n2.47.0\n")
  malformed "rename" 2 "rename and copy patches are not supported"
    "diff --git a/file b/moved\nsimilarity index 100%\nrename from file\nrename to moved\n"
  malformed "submodule patch" 3 "submodule patches are not supported"
    "diff --git a/sub b/sub\nindex 1111111..2222222\nSubproject commit 1111111\n"
  malformed "multiple files" 6 "multi-file patches are not supported"
    (replacement ++ replacement)
  malformed "multiple Git files" 6 "multi-file patches are not supported"
    (replacement ++ gitHeader ++ replacement)
  malformed "missing final patch LF" 5 "patch must end with an LF"
    (replacement.dropEnd 1).toString
  malformed "orphan marker" 7 "unexpected no-newline marker"
    (replacement ++ marker ++ marker)
  malformed "too many lines on one side" 5 "hunk body exceeds its line counts"
    (headers ++ "@@ -1 +1,2 @@\n-x\n-extra\n+y\n+z\n")
  malformed "only context" 3 "hunk contains no changes" (headers ++ "@@ -1 +1 @@\n x\n")
  malformed "closing delimiter without separating space" 3 "expected a unified hunk header"
    (headers ++ "@@ -1 +1 @@title\n-x\n+y\n")
  let crossedLF ← unwrap (parse (headers ++ "@@ -1 +1 @@\n-x\n+y\n" ++ marker ++
    "@@ -2 +2 @@\n-z\n+w\n"))
  reject "a later hunk cannot write after an unterminated line" 2
    "output has a line after an unterminated line" (apply crossedLF "x\nz\n")
  let gappedUnterminated ← unwrap (parse (headers ++ "@@ -1 +1 @@\n-x\n+y\n" ++ marker ++
    "@@ -3 +3 @@\n-z\n+w\n"))
  reject "an unchanged gap line cannot follow an unterminated output line" 2
    "output has a line after an unterminated line"
    (apply gappedUnterminated "x\nmiddle\nz\n")
  malformed "old-side line after marker" 3 "old-side line follows a no-newline marker"
    (headers ++ "@@ -1,2 +1 @@\n-x\n" ++ marker ++ "-y\n+z\n")
  malformed "new-side line after marker" 3 "new-side line follows a no-newline marker"
    (headers ++ "@@ -1 +1,2 @@\n-x\n+y\n" ++ marker ++ "+z\n")
  malformed "empty unterminated line" 3 "invalid line content"
    (headers ++ "@@ -0,0 +1 @@\n+\n" ++ marker)
  let validHunk : Hunk :=
    ⟨⟨1, 1⟩, ⟨1, 1⟩, some "init", #[⟨.remove, ⟨"x", true⟩⟩, ⟨.add, ⟨"y", true⟩⟩]⟩
  for badLabel in ["", "a\nb", "a\rb", "a\tb"] do
    rejectFile s!"validate rejects invalid oldFile {repr badLabel}"
      "file header labels must be nonempty"
      (Patch.file ⟨badLabel, "b/file", #[]⟩ #[validHunk]).validate
    rejectFile s!"validate rejects invalid newFile {repr badLabel}"
      "file header labels must be nonempty"
      (Patch.file ⟨"a/file", badLabel, #[]⟩ #[validHunk]).validate
  rejectFile "validate rejects both /dev/null" "cannot both be /dev/null"
    (Patch.file ⟨"/dev/null", "/dev/null", #[]⟩
      #[{ validHunk with oldRange := ⟨0, 0⟩, newRange := ⟨0, 0⟩ }]).validate
  for badSection in ["a\nb", "a\rb"] do
    let badPatch := Patch.file ⟨"a/file", "b/file", #[]⟩
      #[{ validHunk with sectionHeader := some badSection }]
    reject s!"validate rejects sectionHeader {repr badSection}" 1
      "invalid hunk section header" badPatch.validate
    reject s!"apply rejects sectionHeader {repr badSection}" 1
      "invalid hunk section header" (apply badPatch "x\n")
  for (label, badPrelude, reason) in [
    ("non-git line", #["bogus"], "malformed diff --git header"),
    ("embedded LF", #["diff --git a/f b/f\nextra"], "cannot contain LF or CR"),
    ("embedded CR", #["diff --git a/f b/f\r"], "cannot contain LF or CR"),
    ("non-regular mode", #["diff --git a/f b/f", "new file mode 120000"],
      "invalid Git prelude line")
  ] do
    let badPatch := Patch.file ⟨"a/file", "b/file", badPrelude⟩ #[validHunk]
    rejectFile s!"validate rejects prelude ({label})" reason badPatch.validate
    rejectFile s!"apply rejects prelude ({label})" reason (apply badPatch "x\n")
  let embeddedLfHunk : Hunk :=
    ⟨⟨1, 1⟩, ⟨1, 1⟩, none, #[⟨.remove, ⟨"a\nb", true⟩⟩, ⟨.add, ⟨"c", true⟩⟩]⟩
  let embeddedLfPatch := Patch.file ⟨"a/file", "b/file", #[]⟩ #[embeddedLfHunk]
  reject "validate rejects LF inside TextLine" 1 "invalid line content"
    embeddedLfPatch.validate
  reject "apply rejects LF inside TextLine" 1 "invalid line content"
    (apply embeddedLfPatch "a\nb\n")
  reject "check rejects LF inside TextLine" 1 "invalid line content"
    (Leansplice.check embeddedLfPatch "a\nb\n")
  let countMismatchPatch := Patch.file ⟨"a/file", "b/file", #[]⟩
    #[⟨⟨1, 2⟩, ⟨1, 1⟩, none, #[⟨.remove, ⟨"x", true⟩⟩, ⟨.add, ⟨"y", true⟩⟩]⟩]
  reject "apply rejects direct hunk count mismatch" 1
    "hunk body does not match its line counts" (apply countMismatchPatch "x\n")
  let unchangedHunkPatch := Patch.file ⟨"a/file", "b/file", #[]⟩
    #[⟨⟨1, 1⟩, ⟨1, 1⟩, none, #[⟨.context, ⟨"x", true⟩⟩]⟩]
  reject "apply rejects direct unchanged hunk" 1
    "hunk contains no changes" (apply unchangedHunkPatch "x\n")
  let customDiff := diff "old\n" "new\n" (oldFile := { value := "a/custom name.txt" })
    (newFile := { value := "b/custom name.txt" })
  check "custom-label diff validates" (← unwrap customDiff.validate) ()
  check "custom-label diff round trips" (← unwrap (parse (render customDiff))) customDiff
  check "custom-label diff applies" (← unwrap (apply customDiff "old\n")) "new\n"
  let createDiff ← unwrap (diff? "" "created\n" "/dev/null" "b/new.txt")
  check "creation diff with /dev/null validates" (← unwrap createDiff.validate) ()
  check "creation diff round trips" (← unwrap (parse (render createDiff))) createDiff
  check "creation diff applies" (← unwrap (apply createDiff "")) "created\n"
  let deleteDiff ← unwrap (diff? "gone\n" "" "a/old.txt" "/dev/null")
  check "deletion diff with /dev/null validates" (← unwrap deleteDiff.validate) ()
  check "deletion diff round trips" (← unwrap (parse (render deleteDiff))) deleteDiff
  check "deletion diff applies" (← unwrap (apply deleteDiff "gone\n")) ""
  check "default labels do not depend on the text" (render (diff "" "x\n"))
    "--- a/file\n+++ b/file\n@@ -0,0 +1 @@\n+x\n"
  for badLabel in ["", "a\nb", "a\rb", "a\tb"] do
    check s!"FileLabel rejects {repr badLabel}" (FileLabel.ofString? badLabel) none
    rejectFile s!"diff? rejects old label {repr badLabel}" "file header labels must be nonempty"
      (diff? "x\n" "y\n" badLabel "b/file")
    rejectFile s!"diff? rejects new label {repr badLabel}" "file header labels must be nonempty"
      (diff? "x\n" "x\n" "a/file" badLabel)
  check "FileLabel rejects /dev/null" (FileLabel.ofString? "/dev/null") none
  check "FileLabel keeps the label" ((FileLabel.ofString? "a/é f").map (·.value)) (some "a/é f")
  rejectFile "diff? rejects two missing files" "cannot both be /dev/null"
    (diff? "" "" "/dev/null" "/dev/null")
  rejectFile "diff? rejects text in a missing old file" "requires empty source text"
    (diff? "x\n" "y\n" "/dev/null" "b/file")
  rejectFile "diff? rejects text in a missing new file" "must produce empty text"
    (diff? "x\n" "y\n" "a/file" "/dev/null")
  check "diff? agrees with diff" (← unwrap (diff? "x\n" "y\n" "a/file" "b/file"))
    (diff "x\n" "y\n")
  check "file errors name the patch" (toString (Error.file "reason")) "patch: reason"
  for (suffix, expected) in [("", none), (" ", some ""), (" title", some "title"),
      ("  two spaces", some " two spaces")] do
    let text := headers ++ s!"@@ -1 +1 @@{suffix}\n-old\n+new\n"
    let parsed ← unwrap (parse text)
    let .file _ hunks := parsed | throw (IO.userError "expected a file patch")
    check s!"section header {repr suffix}" (hunks.map (·.sectionHeader)) #[expected]
    check s!"section header {repr suffix} renders" (render parsed) text
  let translated := "\\ ファイル末尾に改行がありません\n"
  let translatedPatch ← unwrap (parse (headers ++ "@@ -1 +1 @@\n-é\n" ++ translated ++
    "+文\n" ++ "\\ Kein Zeilenumbruch am Dateiende.\n"))
  check "translated markers render in English" (render translatedPatch) withoutLF
  check "translated markers apply" (← unwrap (apply translatedPatch "é")) "文"
  malformed "a marker needs a space after the backslash" 5 "expected a context, removal"
    (headers ++ "@@ -1 +1 @@\n-x\n\\No newline\n+y\n")
  -- The added block repeats lines of the kept one; its unique line decides which copy is kept.
  let mut blockSource := ""
  let mut blockTarget := ""
  for i in [:40] do
    blockTarget := blockTarget ++ s!"fn added{i}\n\{\nreturn\n}\n"
  for i in [:40] do
    blockSource := blockSource ++ s!"fn kept{i}\n\{\nreturn\n}\n"
    blockTarget := blockTarget ++ s!"fn kept{i}\n\{\nreturn\n}\n"
  let blockPatch := diff (blockSource ++ "old\n") (blockTarget ++ "new\n") (context := 1000)
  check "unique lines anchor repeated blocks" (countContextPrefix blockPatch "") 160
  check "anchored blocks apply" (← unwrap (apply blockPatch (blockSource ++ "old\n")))
    (blockTarget ++ "new\n")
  let examples := #["", "\n", "é", "é\n", "a\nb\n", "x\r\ny\r\n", "x\n\ny", "--- x\n+++ y\n"]
  for source in examples do
    for target in examples do
      let generated := diff source target
      check "generated patch validates" (← unwrap generated.validate) ()
      let reparsed ← unwrap (parse (render generated))
      check "parse/render round trip" reparsed generated
      check "diff/apply round trip" (← unwrap (apply reparsed source)) target
      check "dry-run accepts generated patch" (← unwrap (Leansplice.check reparsed source)) ()
  let farApart := "same\n1\n2\n3\n4\n5\n6\n7\nsame\n"
  let target := "first\n1\n2\n3\n4\n5\n6\n7\nlast\n"
  let .file _ hunks := diff farApart target
    | throw (IO.userError "expected a multi-hunk patch")
  check "separated changes generate multiple hunks" hunks.size 2
  check "multi-hunk application" (← unwrap (apply (diff farApart target) farApart)) target
  check "zero-context application" (← unwrap (apply (diff farApart target (context := 0)) farApart))
    target
  let .file _ mergedHunks := diff farApart target (context := 100)
    | throw (IO.userError "expected a single-hunk patch for large context")
  check "large context merges whole file into one hunk" mergedHunks.size 1
  check "large-context application"
    (← unwrap (apply (diff farApart target (context := 100)) farApart)) target
  for (label, reps, extra, expectedAnchors) in [
    ("Myers distance 63", 31, true, 30),
    ("Myers distance 64", 32, false, 31),
    ("Myers fallback distance 65 (size diff <= 64)", 32, true, 31),
    ("Myers fallback distance 66", 33, false, 32)
  ] do
    let (mSource, mTarget) := interleavedChanges reps extra
    let mPatch := diff mSource mTarget (context := 100)
    check s!"{label} validates" (← unwrap mPatch.validate) ()
    let mReparsed ← unwrap (parse (render mPatch))
    check s!"{label} parse/render round trip" mReparsed mPatch
    check s!"{label} keeps shared anchors" (countContextPrefix mReparsed "keep ") expectedAnchors
    check s!"{label} diff/apply round trip" (← unwrap (apply mReparsed mSource)) mTarget
  let mut sizeDiffTarget := ""
  for i in [:64] do
    sizeDiffTarget := sizeDiffTarget ++ s!"ins {i}\n"
  sizeDiffTarget := sizeDiffTarget ++ "keep 0\nins 64\n"
  let sizeDiffPatch := diff "keep 0\n" sizeDiffTarget (context := 100)
  check "Myers early-exit distance 65 (size diff > 64) validates"
    (← unwrap sizeDiffPatch.validate) ()
  let sizeDiffReparsed ← unwrap (parse (render sizeDiffPatch))
  check "Myers early-exit distance 65 keeps shared line"
    (countContextPrefix sizeDiffReparsed "keep ") 1
  check "Myers early-exit distance 65 applies"
    (← unwrap (apply sizeDiffReparsed "keep 0\n")) sizeDiffTarget
  let source := repeatedRecords "old" 2048
  let target := repeatedRecords "new" 2048
  let repeated ← unwrap (parse (render (diff source target)))
  check "repeated separator round trip" (← unwrap (apply repeated source)) target
  check "repeated separators stay in context" (countContextPrefix repeated "---") 2048
  let mut seed := 42
  let mut endings := #[]
  let mut sizes := #[]
  for i in [:120] do
    let size := if i < 60 then 32 else 150
    -- Draw sizes from high bits and advance even for zero-length texts.
    let oldSize := (seed >>> 16) % size
    let (source, next) := randomText (randomStep seed) oldSize
    let newSize := (next >>> 16) % size
    let (target, next) := randomText (randomStep next) newSize
    sizes := sizes.push (oldSize, newSize)
    for text in [source, target] do
      unless text.isEmpty do endings := endings.push (text.endsWith "\n")
    seed := randomStep next
    let generated := diff source target (context := i % 5)
    check s!"random validate {i}" (← unwrap generated.validate) ()
    let reparsed ← unwrap (parse (render generated))
    check s!"random round trip {i}" (← unwrap (apply reparsed source)) target
  check "random texts cover both LF states" (endings.contains true && endings.contains false) true
  check "small random pairs vary" (decide ((sizes.extract 0 60).toList.eraseDups.length > 30)) true
  IO.println "Leansplice golden and round-trip tests passed."
