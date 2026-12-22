import Std.Data.HashMap.Basic

namespace Leansplice

/-- A line in a text file, excluding its LF delimiter. -/
structure TextLine where
  text : String
  terminated : Bool := true
  deriving Repr, BEq, Hashable, Inhabited

/-- Operation kind for a single line within a unified diff hunk. -/
inductive EditKind where
  | context
  | remove
  | add
  deriving Repr, BEq, Inhabited

/-- A single context, removal, or addition line within a hunk. -/
structure Edit where
  kind : EditKind
  line : TextLine
  deriving Repr, BEq, Inhabited

/-- Nonempty ranges are one-based; an empty range starts after that many lines. -/
structure LineRange where
  start : Nat
  count : Nat
  deriving Repr, BEq, Inhabited

/-- A unified diff hunk. Nonempty `sectionHeader` strings start with a space and contain no CR or LF. -/
structure Hunk where
  oldRange : LineRange
  newRange : LineRange
  sectionHeader : String := ""
  edits : Array Edit
  deriving Repr, BEq, Inhabited

/-- File labels and optional Git metadata lines. Labels contain no CR, LF, or tab; header-only empty-blob patches retain a three-line Git `prelude`. -/
structure FileHeader where
  oldFile : String
  newFile : String
  prelude : Array String := #[]
  deriving Repr, BEq, Inhabited

/-- A patch to one text file, or an empty patch (no change). -/
inductive Patch where
  | empty
  | file (header : FileHeader) (hunks : Array Hunk)
  deriving Repr, BEq, Inhabited

/-- A failure at a one-based patch line during parsing, or at a one-based hunk index during validation or application (`1` for file-level checks). -/
inductive Error where
  | parse (line : Nat) (message : String)
  | apply (hunk : Nat) (message : String)
  deriving Repr, BEq, Inhabited

instance : ToString Error where
  toString
    | .parse line message => s!"patch line {line}: {message}"
    | .apply hunk message => s!"hunk {hunk}: {message}"

private def EditKind.old (kind : EditKind) : Bool := kind != .add
private def EditKind.new (kind : EditKind) : Bool := kind != .remove

private def EditKind.prefix : EditKind → Char
  | .context => ' '
  | .remove => '-'
  | .add => '+'

private def LineRange.offset (range : LineRange) : Nat :=
  if range.count == 0 then range.start else range.start - 1

private def LineRange.atOffset (offset count : Nat) : LineRange :=
  ⟨if count == 0 then offset else offset + 1, count⟩

private def LineRange.render (range : LineRange) : String :=
  if range.count == 1 then toString range.start else s!"{range.start},{range.count}"

private def noNewline : String := "\\ No newline at end of file"

private def splitText (text : String) : Array TextLine := Id.run do
  let parts := (text.splitOn "\n").toArray
  let mut lines := #[]
  for i in [:parts.size - 1] do
    lines := lines.push ⟨parts[i]!, true⟩
  let last := parts.back!
  return if last.isEmpty then lines else lines.push ⟨last, false⟩

private def validateHunk (hunk : Hunk) : Except String Unit := do
  if (!hunk.sectionHeader.isEmpty && !hunk.sectionHeader.startsWith " ") ||
      hunk.sectionHeader.contains '\n' || hunk.sectionHeader.contains '\r' then
    throw "invalid hunk section header"
  let mut oldCount := 0
  let mut newCount := 0
  let mut oldEnded := false
  let mut newEnded := false
  let mut changed := false
  for edit in hunk.edits do
    if edit.line.text.contains '\n' || (!edit.line.terminated && edit.line.text.isEmpty) then
      throw "invalid line content"
    if edit.kind.old then
      if oldEnded then throw "old-side line follows a no-newline marker"
      oldCount := oldCount + 1
      oldEnded := !edit.line.terminated
    if edit.kind.new then
      if newEnded then throw "new-side line follows a no-newline marker"
      newCount := newCount + 1
      newEnded := !edit.line.terminated
    changed := changed || edit.kind != .context
  if oldCount != hunk.oldRange.count || newCount != hunk.newRange.count then
    throw "hunk body does not match its line counts"
  if (oldCount > 0 && hunk.oldRange.start == 0) ||
     (newCount > 0 && hunk.newRange.start == 0) then
    throw "a nonempty range must start at line 1 or later"
  unless changed do throw "hunk contains no changes"

private def parseAsciiNat? (token : String) : Option Nat :=
  if !token.isEmpty && token.toList.all (fun c => '0' ≤ c && c ≤ '9') then
    token.toNat?
  else
    none

private def parseRange (sign : String) (token : String) : Option LineRange := do
  if !token.startsWith sign then none else
    match (token.drop 1).toString.splitOn "," with
    | [start] => return ⟨← parseAsciiNat? start, 1⟩
    | [start, count] => return ⟨← parseAsciiNat? start, ← parseAsciiNat? count⟩
    | _ => none

private def parseHunkHeader (text : String) : Option Hunk := do
  let oldToken :: newToken :: tail ← pure ((text.drop 3).toString.splitOn " ")
    | none
  let ending := String.intercalate " " tail
  let sectionHeader := (ending.drop 2).toString
  if !ending.startsWith "@@" || (!sectionHeader.isEmpty && !sectionHeader.startsWith " ") then
    none
  else
    return ⟨← parseRange "-" oldToken, ← parseRange "+" newToken, sectionHeader, #[]⟩

private def ensureNoCR (lineNum : Nat) (raw : String) : Except Error Unit := do
  if raw.contains '\r' then
    throw (.parse lineNum "patch headers and markers must use LF line endings")

private def isRegularGitMode (mode : String) : Bool :=
  mode == "100644" || mode == "100755"

private def isHexToken (token : String) : Bool :=
  !token.isEmpty && token.toList.all (fun c =>
    ('0' ≤ c && c ≤ '9') || ('a' ≤ c && c ≤ 'f') || ('A' ≤ c && c ≤ 'F'))

private def validateGitIndexLine (line : String) : Except String Unit := do
  let validateIds (ids : String) : Except String Unit := do
    match ids.splitOn ".." with
    | [oldId, newId] =>
      unless isHexToken oldId && isHexToken newId do
        throw "malformed Git index header"
    | _ => throw "malformed Git index header"
  match line.splitOn " " with
  | ["index", ids] => validateIds ids
  | ["index", ids, mode] =>
    validateIds ids
    unless isRegularGitMode mode do
      throw "unsupported Git file mode"
  | _ => throw "malformed Git index header"

private def hasGitDiffPaths (git : String) : Bool :=
  !git.contains '\n' && !git.contains '\r' &&
    git.startsWith "diff --git " &&
    (((git.drop 11).toString.splitOn " ").filter (!·.isEmpty)).length ≥ 2

private def parseHunks (lines : Array TextLine) (start : Nat)
    (oldFile newFile : String) : Except Error (Array Hunk) := do
  let mut hunks := #[]
  let mut i := start
  while i < lines.size do
    let headerLine := i + 1
    let raw := lines[i]!.text
    ensureNoCR headerLine raw
    let some hunk := if raw.startsWith "@@ " then parseHunkHeader raw else none
      | if raw.startsWith "diff --git " || (!hunks.isEmpty && raw.startsWith "--- ") then
          throw (.parse headerLine "multi-file patches are not supported")
        else if raw == "GIT binary patch" || raw.startsWith "Binary files " then
          throw (.parse headerLine "binary patches are not supported")
        else if raw == "-- " then
          throw (.parse headerLine "git format-patch trailers are not supported")
        else if raw.startsWith "\\" then
          throw (.parse headerLine "unexpected no-newline marker")
        else
          throw (.parse headerLine "expected a unified hunk header")
    i := i + 1
    let mut edits := #[]
    let mut oldCount := 0
    let mut newCount := 0
    while i < lines.size && (oldCount < hunk.oldRange.count || newCount < hunk.newRange.count) do
      let raw := lines[i]!.text
      let kind : EditKind ← match raw.front? with
        | none | some ' ' => pure .context
        | some '-' => pure .remove
        | some '+' => pure .add
        | _ =>
          if raw.contains '\r' then
            throw (.parse (i + 1) "patch headers and markers must use LF line endings")
          else
            throw (.parse (i + 1) "expected a context, removal, or addition line")
      oldCount := oldCount + (if kind.old then 1 else 0)
      newCount := newCount + (if kind.new then 1 else 0)
      if oldCount > hunk.oldRange.count || newCount > hunk.newRange.count then
        throw (.parse (i + 1) "hunk body exceeds its line counts")
      i := i + 1
      if i < lines.size && lines[i]!.text.startsWith "\\" then
        ensureNoCR (i + 1) lines[i]!.text
      let marked := i < lines.size && lines[i]!.text == noNewline
      edits := edits.push ⟨kind, ⟨(raw.drop 1).toString, !marked⟩⟩
      if marked then i := i + 1
    let hunk := { hunk with edits }
    (validateHunk hunk).mapError (.parse headerLine)
    if oldFile == "/dev/null" && hunk.oldRange != ⟨0, 0⟩ then
      throw (.parse headerLine "creation patch hunk must have old range 0,0")
    if newFile == "/dev/null" && hunk.newRange != ⟨0, 0⟩ then
      throw (.parse headerLine "deletion patch hunk must have new range 0,0")
    hunks := hunks.push hunk
  return hunks

private def emptyGitPatchAdding? (prelude : Array String) : Option Bool := do
  let [git, mode, index] := prelude.toList | none
  if prelude.any (fun line => line.contains '\n' || line.contains '\r') then none else
  if !hasGitDiffPaths git then none else
    let adding := mode == "new file mode 100644" || mode == "new file mode 100755"
    let deleting := mode == "deleted file mode 100644" || mode == "deleted file mode 100755"
    if !adding && !deleting then none else
      let ["index", ids] := index.splitOn " " | none
      let [oldId, newId] := ids.splitOn ".." | none
      let (zero, blob) := if adding then (oldId, newId) else (newId, oldId)
      -- Git omits file headers and hunks for an empty regular-file blob.
      let sha1 := "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391"
      let sha256 := "473a0f4c3be8a93681a267e3b1e9a7dcda1185436fe141f7749120a303721813"
      let hashLength :=
        if sha1.startsWith blob then sha1.length
        else if sha256.startsWith blob then sha256.length else 0
      if min zero.length blob.length < 4 || zero.length > blob.length ||
          zero.length > hashLength || !zero.toList.all (· == '0') then
        none
      else
        return adding

private def emptyGitFileHeader? (prelude : Array String) : Option FileHeader := do
  let adding ← emptyGitPatchAdding? prelude
  -- There are no ---/+++ labels to preserve; retain the original Git path line.
  return if adding then ⟨"/dev/null", "b/file", prelude⟩
    else ⟨"a/file", "/dev/null", prelude⟩

private def isValidLabel (label : String) : Bool :=
  !label.isEmpty && !label.contains '\n' && !label.contains '\r' && !label.contains '\t'

private def isEmptyGitPatch (header : FileHeader) : Bool :=
  isValidLabel header.oldFile && isValidLabel header.newFile &&
    match emptyGitPatchAdding? header.prelude with
    | some true => header.oldFile == "/dev/null" && header.newFile != "/dev/null"
    | some false => header.newFile == "/dev/null" && header.oldFile != "/dev/null"
    | none => false

/-- Parse an LF-delimited unified diff. Git's metadata is kept for rendering, not file I/O. -/
def parse (patch : String) : Except Error Patch := do
  if patch.isEmpty then return .empty
  let lines := splitText patch
  unless lines.back!.terminated do
    throw (.parse lines.size "patch must end with an LF")
  let lineAt (index : Nat) : String := (lines[index]?.map (·.text)).getD ""
  let mut i := 0
  let mut prelude := #[]
  let mut hadModeChange := false
  ensureNoCR 1 lines[0]!.text
  if lines[0]!.text.startsWith "From " then
    throw (.parse 1 "git format-patch headers are not supported")
  if lines[0]!.text == "GIT binary patch" || lines[0]!.text.startsWith "Binary files " then
    throw (.parse 1 "binary patches are not supported")
  if lines[0]!.text.startsWith "diff --git " then
    unless hasGitDiffPaths lines[0]!.text do
      throw (.parse 1 "malformed diff --git header")
    prelude := prelude.push lines[0]!.text
    i := i + 1
    if i < lines.size then ensureNoCR (i + 1) (lineAt i)
    if (lineAt i).startsWith "new file mode " then
      unless isRegularGitMode ((lineAt i).drop 14).toString do
        throw (.parse (i + 1) "unsupported Git file mode")
      prelude := prelude.push (lineAt i)
      i := i + 1
    else if (lineAt i).startsWith "deleted file mode " then
      unless isRegularGitMode ((lineAt i).drop 18).toString do
        throw (.parse (i + 1) "unsupported Git file mode")
      prelude := prelude.push (lineAt i)
      i := i + 1
    else if (lineAt i).startsWith "old mode " then
      unless isRegularGitMode ((lineAt i).drop 9).toString do
        throw (.parse (i + 1) "unsupported Git file mode")
      if i + 1 >= lines.size then
        throw (.parse lines.size "expected new mode after old mode")
      ensureNoCR (i + 2) (lineAt (i + 1))
      unless (lineAt (i + 1)).startsWith "new mode " do
        throw (.parse (i + 2) "expected new mode after old mode")
      unless isRegularGitMode ((lineAt (i + 1)).drop 9).toString do
        throw (.parse (i + 2) "unsupported Git file mode")
      hadModeChange := true
      i := i + 2
    else if (lineAt i).startsWith "new mode " then
      throw (.parse (i + 1) "unexpected new mode without old mode")
    if i < lines.size then ensureNoCR (i + 1) (lineAt i)
    if (lineAt i).startsWith "index " then
      (validateGitIndexLine (lineAt i)).mapError (.parse (i + 1))
      prelude := prelude.push (lineAt i)
      i := i + 1
  if i == lines.size then
    if let some header := emptyGitFileHeader? prelude then
      return .file header #[]
    if hadModeChange then
      throw (.parse lines.size "mode-only patches are not supported")
    if prelude.size == 3 then
      throw (.parse lines.size "header-only Git patch must add or delete an empty blob")
  if i < lines.size then
    let next := lineAt i
    ensureNoCR (i + 1) next
    if next == "GIT binary patch" || next.startsWith "Binary files " then
      throw (.parse (i + 1) "binary patches are not supported")
    if next.startsWith "similarity index " || next.startsWith "dissimilarity index " ||
        next.startsWith "rename from " || next.startsWith "rename to " ||
        next.startsWith "copy from " || next.startsWith "copy to " then
      throw (.parse (i + 1) "rename and copy patches are not supported")
    if next.startsWith "Subproject commit " then
      throw (.parse (i + 1) "submodule patches are not supported")
  let readLabel (index : Nat) (marker : String) : Except Error String := do
    let errLine := min (index + 1) lines.size
    if index < lines.size then
      ensureNoCR (index + 1) (lineAt index)
    let raw := lineAt index
    let label := ((raw.drop 4).takeWhile (· != '\t')).toString
    if !raw.startsWith marker || label.isEmpty then
      throw (.parse errLine s!"expected a {marker.trimAscii.toString} file header")
    return label
  let oldFile ← readLabel i "--- "
  let newFile ← readLabel (i + 1) "+++ "
  if oldFile == "/dev/null" && newFile == "/dev/null" then
    throw (.parse (i + 2) "old and new file headers cannot both be /dev/null")
  if prelude.any (·.startsWith "new file mode ") &&
      (oldFile != "/dev/null" || newFile == "/dev/null") then
    throw (.parse (i + 1) "new file mode requires --- /dev/null and a target file header")
  if prelude.any (·.startsWith "deleted file mode ") &&
      (newFile != "/dev/null" || oldFile == "/dev/null") then
    throw (.parse (i + 2) "deleted file mode requires +++ /dev/null and a source file header")
  let hunks ← parseHunks lines (i + 2) oldFile newFile
  if hunks.isEmpty then throw (.parse lines.size "expected at least one hunk")
  return .file ⟨oldFile, newFile, prelude⟩ hunks

private def renderLabel (label : String) : String :=
  if label.contains ' ' then label.push '\t' else label

/-- Render a validated patch, using the short form for ranges of one line. -/
def render : Patch → String
  | .empty => ""
  | .file header hunks => Id.run do
    let mut out := ""
    for line in header.prelude do
      out := (out ++ line).push '\n'
    if hunks.isEmpty && isEmptyGitPatch header then
      return out
    out := out ++ s!"--- {renderLabel header.oldFile}\n+++ {renderLabel header.newFile}\n"
    for hunk in hunks do
      out := out ++
        s!"@@ -{hunk.oldRange.render} +{hunk.newRange.render} @@{hunk.sectionHeader}\n"
      for edit in hunk.edits do
        out := ((out.push edit.kind.prefix) ++ edit.line.text).push '\n'
        if !edit.line.terminated then
          out := (out ++ noNewline).push '\n'
    return out

private def isGitFileModeHeader (line : String) : Bool :=
  (line.startsWith "new file mode " && isRegularGitMode ((line.drop 14).toString)) ||
  (line.startsWith "deleted file mode " && isRegularGitMode ((line.drop 18).toString))

private def validatePrelude (prelude : Array String) : Except String Unit := do
  for line in prelude do
    if line.contains '\n' || line.contains '\r' then
      throw "patch prelude lines cannot contain LF or CR"
  match prelude.toList with
  | [] => pure ()
  | [git] =>
    unless hasGitDiffPaths git do throw "malformed diff --git header"
  | [git, second] =>
    unless hasGitDiffPaths git do throw "malformed diff --git header"
    if second.startsWith "index " then
      validateGitIndexLine second
    else unless isGitFileModeHeader second do
      throw "invalid Git prelude line"
  | [git, mode, index] =>
    unless hasGitDiffPaths git do throw "malformed diff --git header"
    unless isGitFileModeHeader mode do throw "unsupported Git file mode"
    validateGitIndexLine index
  | _ => throw "invalid Git prelude"

private def validateFilePatch (header : FileHeader) (hunks : Array Hunk) :
    Except Error Unit := do
  unless isValidLabel header.oldFile && isValidLabel header.newFile do
    throw (.apply 1 "file header labels must be nonempty and contain no LF, CR, or tab")
  if header.oldFile == "/dev/null" && header.newFile == "/dev/null" then
    throw (.apply 1 "old and new file headers cannot both be /dev/null")
  (validatePrelude header.prelude).mapError (Error.apply 1)
  if header.prelude.any (·.startsWith "new file mode ") &&
      (header.oldFile != "/dev/null" || header.newFile == "/dev/null") then
    throw (.apply 1 "new file mode requires --- /dev/null and a target file header")
  if header.prelude.any (·.startsWith "deleted file mode ") &&
      (header.newFile != "/dev/null" || header.oldFile == "/dev/null") then
    throw (.apply 1 "deleted file mode requires +++ /dev/null and a source file header")
  if hunks.isEmpty then
    unless isEmptyGitPatch header do
      throw (.apply 1 "expected at least one hunk")
  for h in [:hunks.size] do
    let fail := Error.apply (h + 1)
    let hunk := hunks[h]!
    (validateHunk hunk).mapError fail
    if header.oldFile == "/dev/null" && hunk.oldRange != ⟨0, 0⟩ then
      throw (fail "creation patch hunk must have old range 0,0")
    if header.newFile == "/dev/null" && hunk.newRange != ⟨0, 0⟩ then
      throw (fail "deletion patch hunk must have new range 0,0")

/-- Validate labels, Git metadata, section headers, hunk counts, and `/dev/null` invariants before rendering or applying a constructed patch. -/
def Patch.validate : Patch → Except Error Unit
  | .empty => .ok ()
  | .file header hunks => validateFilePatch header hunks

private def stripTrailingCR (text : String) : String :=
  if text.endsWith "\r" then (text.dropEnd 1).toString else text

private def lineMismatchMessage (lineNum : Nat) (actual expected : TextLine) : String :=
  let base := s!"source line {lineNum} does not match"
  if actual.text == expected.text then
    s!"{base} (differs only in final newline)"
  else if actual.terminated == expected.terminated &&
      stripTrailingCR actual.text == stripTrailingCR expected.text then
    s!"{base} (differs only in trailing CR)"
  else
    base

private def applyHunks (hunks : Array Hunk) (input : Array TextLine) :
    Except Error (Array TextLine) := do
  let mut cursor := 0
  let mut output : Array TextLine := #[]
  for h in [:hunks.size] do
    let fail := Error.apply (h + 1)
    let hunk := hunks[h]!
    (validateHunk hunk).mapError fail
    let oldOffset := hunk.oldRange.offset
    if oldOffset < cursor then
      throw (fail
        s!"old range is out of bounds or overlaps an earlier hunk (offset {oldOffset} precedes cursor {cursor})")
    if oldOffset + hunk.oldRange.count > input.size then
      throw (fail
        s!"old range is out of bounds or overlaps an earlier hunk (end {oldOffset + hunk.oldRange.count} exceeds source length {input.size})")
    let gap := oldOffset - cursor
    let expectedNewOffset := output.size + gap
    if hunk.newRange.offset != expectedNewOffset then
      throw (fail
        s!"new range does not match the output line number (expected offset {expectedNewOffset}, got {hunk.newRange.offset})")
    for i in [cursor:oldOffset] do
      if (output.back?.map (! ·.terminated)).getD false then
        throw (fail "output has a line after an unterminated line")
      output := output.push input[i]!
    cursor := oldOffset
    for edit in hunk.edits do
      if edit.kind.old then
        let actual := input[cursor]!
        if actual != edit.line then
          throw (fail (lineMismatchMessage (cursor + 1) actual edit.line))
        cursor := cursor + 1
      if edit.kind.new then
        if (output.back?.map (! ·.terminated)).getD false then
          throw (fail "output has a line after an unterminated line")
        output := output.push edit.line
  if cursor < input.size && (output.back?.map (! ·.terminated)).getD false then
    throw (.apply hunks.size
      s!"output has a line after an unterminated line ({input.size - cursor} trailing source lines remain)")
  return output ++ input.extract cursor input.size

private def applyFile (header : FileHeader) (hunks : Array Hunk) (source : String) :
    Except Error (Array TextLine) := do
  validateFilePatch header hunks
  if header.oldFile == "/dev/null" && !source.isEmpty then
    throw (.apply 1 "a creation patch requires empty source text")
  let lines ← applyHunks hunks (splitText source)
  if header.newFile == "/dev/null" && !lines.isEmpty then
    throw (.apply (max 1 hunks.size) "a deletion patch must produce empty text")
  return lines

private def joinText (lines : Array TextLine) : String := Id.run do
  let mut output := ""
  for line in lines do
    output := output ++ line.text
    if line.terminated then output := output.push '\n'
  return output

/-- Check the same constraints as `apply`, without serializing the result. -/
def check (patch : Patch) (source : String) : Except Error Unit :=
  match patch with
  | .empty => .ok ()
  | .file header hunks => (applyFile header hunks source).map (fun _ => ())

/-- Apply at the stated coordinates, checking every old-side line and its LF. -/
def apply (patch : Patch) (source : String) : Except Error String :=
  match patch with
  | .empty => .ok source
  | .file header hunks => (applyFile header hunks source).map joinText

/-- A dry run succeeds or reports exactly the same error as a full application. -/
theorem check_eq_apply_map (patch : Patch) (source : String) :
    check patch source = (apply patch source).map (fun _ => ()) := by
  cases patch with
  | empty => rfl
  | file header hunks =>
    cases h : applyFile header hunks source <;> simp [check, apply, h, Except.map]

private def diagonalY (x depth index : Nat) : Nat :=
  (Int.ofNat x + Int.ofNat depth - 2 * Int.ofNat index).toNat

private def previousDiagonal (last : Array Nat) (index : Nat) : Nat :=
  if index == 0 || (index < last.size && last[index - 1]! < last[index]!) then
    index
  else
    index - 1

private def traceMatches (frontiers : Array (Array Nat)) (endX endY : Nat) :
    Array (Nat × Nat) := Id.run do
  let mut pairs := #[]
  let mut x := endX
  let mut y := endY
  for i in [:frontiers.size] do
    let depth := frontiers.size - i
    let diagonal := ((Int.ofNat x - Int.ofNat y + Int.ofNat depth) / 2).toNat
    let previous := previousDiagonal frontiers[depth - 1]! diagonal
    let xBefore := frontiers[depth - 1]![previous]!
    let yBefore := diagonalY xBefore (depth - 1) previous
    while x > xBefore && y > yBefore do
      x := x - 1
      y := y - 1
      pairs := pairs.push (x, y)
    x := xBefore
    y := yBefore
  while x > 0 && y > 0 do
    x := x - 1
    y := y - 1
    pairs := pairs.push (x, y)
  return pairs.reverse

private def myersMatches (source target : Array TextLine) (limit : Nat) :
    Option (Array (Nat × Nat)) := Id.run do
  if source.size > target.size + limit || target.size > source.size + limit then
    return none
  let mut frontiers : Array (Array Nat) := #[]
  for depth in [:limit + 1] do
    let mut next : Array Nat := #[]
    for diagonal in [:depth + 1] do
      let mut x := 0
      if depth > 0 then
        let last := frontiers.back!
        let previous := previousDiagonal last diagonal
        x := last[previous]! + (if previous == diagonal then 0 else 1)
      let mut y := diagonalY x depth diagonal
      while x < source.size && y < target.size && source[x]! == target[y]! do
        x := x + 1
        y := y + 1
      if x == source.size && y == target.size then
        return some (traceMatches frontiers x y)
      next := next.push x
    frontiers := frontiers.push next
  return none

private structure Anchor where
  source : Nat
  target : Nat
  previous : Option Nat
  deriving Inhabited

private def anchorMatches (source target : Array TextLine) : Array (Nat × Nat) := Id.run do
  let mut positions : Std.HashMap TextLine (List Nat) := {}
  for i in [:target.size] do
    let j := target.size - i - 1
    positions := positions.alter target[j]! fun rest => some (j :: rest.getD [])
  let mut anchors : Array Anchor := #[]
  let mut tails : Array Nat := #[]
  for i in [:source.size] do
    let line := source[i]!
    if let j :: rest := positions.getD line [] then
      positions := positions.insert line rest
      let mut low := 0
      let mut high := tails.size
      if tails.back?.any (fun k => anchors[k]!.target < j) then
        low := high
      while low < high do
        let mid := (low + high) / 2
        if anchors[tails[mid]!]!.target < j then
          low := mid + 1
        else
          high := mid
      let previous := if low == 0 then none else some tails[low - 1]!
      let index := anchors.size
      anchors := anchors.push ⟨i, j, previous⟩
      tails := if low == tails.size then tails.push index else tails.set! low index
  let mut next := tails.back?
  let mut pairs := #[]
  while let some i := next do
    let anchor := anchors[i]!
    pairs := pairs.push (anchor.source, anchor.target)
    next := anchor.previous
  return pairs.reverse

private def editScript (source target : Array TextLine) : Array Edit := Id.run do
  let mut edits := #[]
  let mut prefixLength := 0
  while prefixLength < min source.size target.size &&
      source[prefixLength]! == target[prefixLength]! do
    edits := edits.push ⟨.context, source[prefixLength]!⟩
    prefixLength := prefixLength + 1
  let mut oldStop := source.size
  let mut newStop := target.size
  while oldStop > prefixLength && newStop > prefixLength &&
      source[oldStop - 1]! == target[newStop - 1]! do
    oldStop := oldStop - 1
    newStop := newStop - 1
  let oldMiddle := source.extract prefixLength oldStop
  let newMiddle := target.extract prefixLength newStop
  let pairs :=
    if oldMiddle.isEmpty || newMiddle.isEmpty then #[]
    else
      match myersMatches oldMiddle newMiddle 64 with
      | some pairs => pairs
      | none => anchorMatches oldMiddle newMiddle
  let mut oldCursor := prefixLength
  let mut newCursor := prefixLength
  for (oldIndex, newIndex) in pairs.push (oldMiddle.size, newMiddle.size) do
    let i := oldIndex + prefixLength
    let j := newIndex + prefixLength
    for k in [oldCursor:i] do
      edits := edits.push ⟨.remove, source[k]!⟩
    for k in [newCursor:j] do
      edits := edits.push ⟨.add, target[k]!⟩
    if i < oldStop then
      edits := edits.push ⟨.context, source[i]!⟩
      oldCursor := i + 1
      newCursor := j + 1
  for i in [oldStop:source.size] do
    edits := edits.push ⟨.context, source[i]!⟩
  return edits

private def diffWindows (edits : Array Edit) (context : Nat) :
    Array (Nat × Nat) := Id.run do
  let mut windows := #[]
  let mut current : Option (Nat × Nat) := none
  for i in [:edits.size] do
    if edits[i]!.kind != .context then
      let start := i - context
      let stop := min (i + context + 1) edits.size
      if let some (previousStart, previousStop) := current then
        if start ≤ previousStop then
          current := some (previousStart, stop)
        else
          windows := windows.push (previousStart, previousStop)
          current := some (start, stop)
      else
        current := some (start, stop)
  return if let some window := current then windows.push window else windows

/-- Generate a unified patch with three context lines by default. Labels have no LF or tab. -/
def diff (source target : String) (oldFile := "a/file") (newFile := "b/file")
    (context : Nat := 3) : Patch := Id.run do
  let edits := editScript (splitText source) (splitText target)
  let windows := diffWindows edits context
  if windows.isEmpty then return .empty
  let mut oldOffset := 0
  let mut newOffset := 0
  let mut previousStop := 0
  let mut hunks := #[]
  for (start, stop) in windows do
    let gap := start - previousStop
    oldOffset := oldOffset + gap
    newOffset := newOffset + gap
    let mut body := #[]
    let mut oldCount := 0
    let mut newCount := 0
    for i in [start:stop] do
      let edit := edits[i]!
      body := body.push edit
      if edit.kind.old then oldCount := oldCount + 1
      if edit.kind.new then newCount := newCount + 1
    hunks := hunks.push {
      oldRange := .atOffset oldOffset oldCount
      newRange := .atOffset newOffset newCount
      edits := body
    }
    oldOffset := oldOffset + oldCount
    newOffset := newOffset + newCount
    previousStop := stop
  return .file ⟨oldFile, newFile, #[]⟩ hunks

end Leansplice
