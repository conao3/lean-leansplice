import Std.Data.HashMap.Basic

namespace Leansplice

/-- A line in a text file, excluding its LF delimiter. -/
structure TextLine where
  text : String
  terminated : Bool := true
  deriving Repr, BEq, ReflBEq, LawfulBEq, Hashable, Inhabited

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

/-- A unified diff hunk. `sectionHeader` is the text after the closing `@@` and its separating space, and contains no CR or LF. -/
structure Hunk where
  oldRange : LineRange
  newRange : LineRange
  sectionHeader : Option String := none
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

/-- A failure at a one-based patch line during parsing, at a one-based hunk index during validation or application, or in the patch as a whole. -/
inductive Error where
  | parse (line : Nat) (message : String)
  | apply (hunk : Nat) (message : String)
  | file (message : String)
  deriving Repr, BEq, Inhabited

/-- Whether a string can be a `---` or `+++` label: nonempty, without LF, CR, or tab. -/
def isValidLabel (label : String) : Bool :=
  label != "" && label.toList.all fun c => c != '\n' && c != '\r' && c != '\t'

/-- A label that names a file: a valid header label other than `/dev/null`. A literal is checked at compile time: `{ value := "a/file" }`. -/
structure FileLabel where
  value : String
  isNamed : (isValidLabel value && value != "/dev/null") = true := by decide
  deriving Repr, DecidableEq

/-- Check a label at run time. -/
def FileLabel.ofString? (value : String) : Option FileLabel :=
  if h : (isValidLabel value && value != "/dev/null") = true then some ⟨value, h⟩ else none

instance : ToString FileLabel := ⟨FileLabel.value⟩

instance : ToString Error where
  toString
    | .parse line message => s!"patch line {line}: {message}"
    | .apply hunk message => s!"hunk {hunk}: {message}"
    | .file message => s!"patch: {message}"

/-- Whether a line of this kind belongs to the old text. -/
def EditKind.old (kind : EditKind) : Bool := kind != .add

/-- Whether a line of this kind belongs to the new text. -/
def EditKind.new (kind : EditKind) : Bool := kind != .remove

private def EditKind.prefix : EditKind → Char
  | .context => ' '
  | .remove => '-'
  | .add => '+'

/-- The number of lines before the range. -/
def LineRange.offset (range : LineRange) : Nat :=
  if range.count == 0 then range.start else range.start - 1

/-- The range of `count` lines that follow the first `offset` lines. -/
def LineRange.atOffset (offset count : Nat) : LineRange :=
  ⟨if count == 0 then offset else offset + 1, count⟩

private def LineRange.render (range : LineRange) : String :=
  if range.count == 1 then toString range.start else s!"{range.start},{range.count}"

private def noNewline : String := "\\ No newline at end of file"

namespace Internal

/-- Text lines for the pieces between LFs; the last piece has no LF of its own. -/
def linesOfPieces (lines : Array TextLine) : List String → Array TextLine
  | [] => lines
  | [last] => if last == "" then lines else lines.push ⟨last, false⟩
  | piece :: rest => linesOfPieces (lines.push ⟨piece, true⟩) rest

/-- Split text after each LF. -/
def splitText (text : String) : Array TextLine :=
  linesOfPieces #[] ((text.split '\n').toList.map (·.copy))

/-- Append one line and its LF, if it has one. -/
def appendLine (output : String) (line : TextLine) : String :=
  if line.terminated then (output ++ line.text).push '\n' else output ++ line.text

/-- Concatenate lines; the inverse of `splitText`. -/
def joinText (lines : Array TextLine) : String :=
  lines.foldl appendLine ""

/-- Whether another line can follow these lines: the last one, if any, has an LF. -/
def canAppend (lines : Array TextLine) : Bool :=
  lines.back?.all (·.terminated)

/-- Line counts and line endings of the hunk body read so far. -/
structure BodyState where
  oldCount : Nat := 0
  newCount : Nat := 0
  oldEnded : Bool := false
  newEnded : Bool := false
  changed : Bool := false

/-- Check one line of a hunk body and count it. -/
def BodyState.add (state : BodyState) (edit : Edit) : Except String BodyState :=
  if edit.line.text.contains '\n' || (!edit.line.terminated && edit.line.text == "") then
    .error "invalid line content"
  else if edit.kind.old && state.oldEnded then
    .error "old-side line follows a no-newline marker"
  else if edit.kind.new && state.newEnded then
    .error "new-side line follows a no-newline marker"
  else
    .ok {
      oldCount := if edit.kind.old then state.oldCount + 1 else state.oldCount
      newCount := if edit.kind.new then state.newCount + 1 else state.newCount
      oldEnded := if edit.kind.old then !edit.line.terminated else state.oldEnded
      newEnded := if edit.kind.new then !edit.line.terminated else state.newEnded
      changed := state.changed || edit.kind != .context
    }

/-- Check a hunk on its own: its section header, body, line counts, and ranges. -/
def validateHunk (hunk : Hunk) : Except String Unit := do
  if hunk.sectionHeader.any fun text => text.contains '\n' || text.contains '\r' then
    throw "invalid hunk section header"
  let body ← hunk.edits.foldlM BodyState.add {}
  if body.oldCount != hunk.oldRange.count || body.newCount != hunk.newRange.count then
    throw "hunk body does not match its line counts"
  if (body.oldCount > 0 && hunk.oldRange.start == 0) ||
     (body.newCount > 0 && hunk.newRange.start == 0) then
    throw "a nonempty range must start at line 1 or later"
  unless body.changed do throw "hunk contains no changes"

end Internal

open Internal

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
  let sectionHeader ←
    if ending == "@@" then some none
    else if ending.startsWith "@@ " then some (some (ending.drop 3).toString)
    else none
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
    (oldFile newFile : String) : Except Error (Array Hunk × Nat) := do
  let mut hunks := #[]
  let mut i := start
  while i < lines.size do
    let headerLine := i + 1
    let raw := lines[i]!.text
    ensureNoCR headerLine raw
    -- Only recognize file boundaries between complete hunks.
    if raw.startsWith "diff --git " || (!hunks.isEmpty && raw.startsWith "--- ") then break
    let some hunk := if raw.startsWith "@@ " then parseHunkHeader raw else none
      | if raw == "GIT binary patch" || raw.startsWith "Binary files " then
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
      -- Git and GNU diff translate the words after the backslash and space.
      let marked := i < lines.size && lines[i]!.text.startsWith "\\ "
      edits := edits.push ⟨kind, ⟨(raw.drop 1).toString, !marked⟩⟩
      if marked then i := i + 1
    let hunk := { hunk with edits }
    (validateHunk hunk).mapError (.parse headerLine)
    if oldFile == "/dev/null" && hunk.oldRange != ⟨0, 0⟩ then
      throw (.parse headerLine "creation patch hunk must have old range 0,0")
    if newFile == "/dev/null" && hunk.newRange != ⟨0, 0⟩ then
      throw (.parse headerLine "deletion patch hunk must have new range 0,0")
    hunks := hunks.push hunk
  return (hunks, i)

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

/-- Whether the headers describe a Git patch that adds or deletes an empty file without hunks. -/
def Internal.isEmptyGitPatch (header : FileHeader) : Bool :=
  isValidLabel header.oldFile && isValidLabel header.newFile &&
    match emptyGitPatchAdding? header.prelude with
    | some true => header.oldFile == "/dev/null" && header.newFile != "/dev/null"
    | some false => header.newFile == "/dev/null" && header.oldFile != "/dev/null"
    | none => false

private def parseSection (lines : Array TextLine) (start : Nat) :
    Except Error (Patch × Nat) := do
  let lineAt (index : Nat) : String := (lines[index]?.map (·.text)).getD ""
  let mut i := start
  let mut prelude := #[]
  let mut hadModeChange := false
  ensureNoCR (start + 1) lines[start]!.text
  if lines[start]!.text.startsWith "From " then
    throw (.parse (start + 1) "git format-patch headers are not supported")
  if lines[start]!.text == "GIT binary patch" || lines[start]!.text.startsWith "Binary files " then
    throw (.parse (start + 1) "binary patches are not supported")
  if lines[start]!.text.startsWith "diff --git " then
    unless hasGitDiffPaths lines[start]!.text do
      throw (.parse (start + 1) "malformed diff --git header")
    prelude := prelude.push lines[start]!.text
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
  let atEnd := i == lines.size || (lineAt i).startsWith "diff --git "
  if atEnd || (lineAt i).startsWith "--- " then
    if let some header := emptyGitFileHeader? prelude then
      return (.file header #[], i)
  if atEnd then
    if hadModeChange then
      throw (.parse i "mode-only patches are not supported")
    if prelude.size == 3 then
      throw (.parse i "header-only Git patch must add or delete an empty blob")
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
  let (hunks, stop) ← parseHunks lines (i + 2) oldFile newFile
  if hunks.isEmpty then throw (.parse stop "expected at least one hunk")
  return (.file ⟨oldFile, newFile, prelude⟩ hunks, stop)

private def patchLines (text : String) : Except Error (Array TextLine) := do
  let lines := splitText text
  if !lines.isEmpty && !lines.back!.terminated then
    throw (.parse lines.size "patch must end with an LF")
  return lines

/-- Parse one file, rejecting any remaining sections. -/
def parse (patch : String) : Except Error Patch := do
  let lines ← patchLines patch
  if lines.isEmpty then return .empty
  let (file, stop) ← parseSection lines 0
  if stop != lines.size then
    throw (.parse (stop + 1) "multi-file patches are not supported here; use parseMany")
  return file

/-- Parse a sequence of unified or Git sections with global diagnostic line numbers. -/
def parseMany (text : String) : Except Error (Array Patch) := do
  let lines ← patchLines text
  let mut files := #[]
  let mut i := 0
  while i < lines.size do
    let (file, stop) ← parseSection lines i
    files := files.push file
    i := stop
  return files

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
        s!"@@ -{hunk.oldRange.render} +{hunk.newRange.render} @@{(hunk.sectionHeader.map (" " ++ ·)).getD ""}\n"
      for edit in hunk.edits do
        out := ((out.push edit.kind.prefix) ++ edit.line.text).push '\n'
        if !edit.line.terminated then
          out := (out ++ noNewline).push '\n'
    return out

private def isGitFileModeHeader (line : String) : Bool :=
  (line.startsWith "new file mode " && isRegularGitMode ((line.drop 14).toString)) ||
  (line.startsWith "deleted file mode " && isRegularGitMode ((line.drop 18).toString))

/-- Check the Git metadata lines before the file headers. -/
def Internal.validatePrelude (prelude : Array String) : Except String Unit := do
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

/-- Check a hunk against the file headers. -/
def Internal.validateFileHunk (header : FileHeader) (hunk : Hunk) : Except String Unit := do
  validateHunk hunk
  if header.oldFile == "/dev/null" && hunk.oldRange != ⟨0, 0⟩ then
    throw "creation patch hunk must have old range 0,0"
  if header.newFile == "/dev/null" && hunk.newRange != ⟨0, 0⟩ then
    throw "deletion patch hunk must have new range 0,0"

/-- Check hunks in order; `index` is the one-based number of the first one. -/
def Internal.validateHunks (header : FileHeader) (index : Nat) :
    List Hunk → Except Error Unit
  | [] => .ok ()
  | hunk :: rest =>
    match validateFileHunk header hunk with
    | .error message => .error (.apply index message)
    | .ok () => validateHunks header (index + 1) rest

/-- Check two header labels on their own. -/
def Internal.validateLabels (oldFile newFile : String) : Except Error Unit := do
  unless isValidLabel oldFile && isValidLabel newFile do
    throw (.file "file header labels must be nonempty and contain no LF, CR, or tab")
  if oldFile == "/dev/null" && newFile == "/dev/null" then
    throw (.file "old and new file headers cannot both be /dev/null")

/-- Check the file headers, the Git prelude, and every hunk. -/
def Internal.validateFilePatch (header : FileHeader) (hunks : Array Hunk) :
    Except Error Unit := do
  validateLabels header.oldFile header.newFile
  (validatePrelude header.prelude).mapError Error.file
  if header.prelude.any (·.startsWith "new file mode ") &&
      (header.oldFile != "/dev/null" || header.newFile == "/dev/null") then
    throw (.file "new file mode requires --- /dev/null and a target file header")
  if header.prelude.any (·.startsWith "deleted file mode ") &&
      (header.newFile != "/dev/null" || header.oldFile == "/dev/null") then
    throw (.file "deleted file mode requires +++ /dev/null and a source file header")
  if hunks.isEmpty && !isEmptyGitPatch header then
    throw (.file "expected at least one hunk")
  -- The parser consumes an empty-blob prelude as a complete file section.
  if !hunks.isEmpty && !header.prelude.isEmpty && isEmptyGitPatch header then
    throw (.file "empty Git file patch cannot contain hunks")
  validateHunks header 1 hunks.toList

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

/-- The next source line to read and the output so far. -/
structure Internal.ApplyState where
  cursor : Nat := 0
  output : Array TextLine := #[]

/-- Apply one line of a hunk body. -/
def Internal.applyEdit (input : Array TextLine) (state : ApplyState) (edit : Edit) :
    Except String ApplyState :=
  let ⟨cursor, output⟩ := state
  if edit.kind.old && input[cursor]? != some edit.line then
    .error (lineMismatchMessage (cursor + 1) (input[cursor]?.getD default) edit.line)
  else if edit.kind.new && !canAppend output then
    .error "output has a line after an unterminated line"
  else
    .ok {
      cursor := if edit.kind.old then cursor + 1 else cursor
      output := if edit.kind.new then output.push edit.line else output
    }

/-- Copy the lines before a hunk and apply the hunk at its stated coordinates. -/
def Internal.applyHunk (input : Array TextLine) (state : ApplyState) (hunk : Hunk) :
    Except String ApplyState :=
  let ⟨cursor, output⟩ := state
  let oldOffset := hunk.oldRange.offset
  let oldStop := oldOffset + hunk.oldRange.count
  if oldOffset < cursor then
    .error s!"old range is out of bounds or overlaps an earlier hunk (offset {oldOffset} precedes cursor {cursor})"
  else if oldStop > input.size then
    .error s!"old range is out of bounds or overlaps an earlier hunk (end {oldStop} exceeds source length {input.size})"
  else
    let expected := output.size + (oldOffset - cursor)
    if hunk.newRange.offset != expected then
      .error s!"new range does not match the output line number (expected offset {expected}, got {hunk.newRange.offset})"
    else if cursor < oldOffset && !canAppend output then
      .error "output has a line after an unterminated line"
    else
      hunk.edits.foldlM (applyEdit input) ⟨oldOffset, output ++ input.extract cursor oldOffset⟩

/-- Apply hunks in order; `index` is the one-based number of the first one. -/
def Internal.applyHunks (input : Array TextLine) (index : Nat) (state : ApplyState) :
    List Hunk → Except Error ApplyState
  | [] => .ok state
  | hunk :: rest =>
    match applyHunk input state hunk with
    | .error message => .error (.apply index message)
    | .ok next => applyHunks input (index + 1) next rest

/-- Validate a file patch and apply it to source lines. -/
def Internal.applyFile (header : FileHeader) (hunks : Array Hunk) (source : String) :
    Except Error (Array TextLine) := do
  validateFilePatch header hunks
  if header.oldFile == "/dev/null" && source != "" then
    throw (.file "a creation patch requires empty source text")
  let input := splitText source
  let ⟨cursor, output⟩ ← applyHunks input 1 {} hunks.toList
  if cursor < input.size && !canAppend output then
    throw (.apply hunks.size
      s!"output has a line after an unterminated line ({input.size - cursor} trailing source lines remain)")
  let lines := output ++ input.extract cursor input.size
  if header.newFile == "/dev/null" && !lines.isEmpty then
    throw (.file "a deletion patch must produce empty text")
  return lines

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

/-- The longest chain of candidate pairs that increases on both sides. The input increases on the source side. -/
private def longestChain (candidates : Array (Nat × Nat)) : Array (Nat × Nat) := Id.run do
  let mut anchors : Array Anchor := #[]
  let mut tails : Array Nat := #[]
  for (i, j) in candidates do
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

private def linePositions (lines : Array TextLine) : Std.HashMap TextLine (List Nat) := Id.run do
  let mut positions : Std.HashMap TextLine (List Nat) := {}
  for i in [:lines.size] do
    let j := lines.size - i - 1
    positions := positions.alter lines[j]! fun rest => some (j :: rest.getD [])
  return positions

/-- Pair the lines that occur exactly once on each side. -/
private def uniqueMatches (source target : Array TextLine) : Array (Nat × Nat) := Id.run do
  let sourcePositions := linePositions source
  let targetPositions := linePositions target
  let mut candidates := #[]
  for i in [:source.size] do
    let line := source[i]!
    if let [_] := sourcePositions.getD line [] then
      if let [j] := targetPositions.getD line [] then
        candidates := candidates.push (i, j)
  return longestChain candidates

/-- Pair the occurrences of each line in order. -/
private def occurrenceMatches (source target : Array TextLine) : Array (Nat × Nat) := Id.run do
  let mut positions := linePositions target
  let mut candidates := #[]
  for i in [:source.size] do
    let line := source[i]!
    if let j :: rest := positions.getD line [] then
      positions := positions.insert line rest
      candidates := candidates.push (i, j)
  return longestChain candidates

/-- Match the common edges of two blocks, and pass what is left between them to `inner`. -/
private def matchTrimmed (source target : Array TextLine)
    (inner : Array TextLine → Array TextLine → Array (Nat × Nat)) : Array (Nat × Nat) := Id.run do
  let mut pairs := #[]
  let mut start := 0
  while start < min source.size target.size && source[start]! == target[start]! do
    pairs := pairs.push (start, start)
    start := start + 1
  let mut oldStop := source.size
  let mut newStop := target.size
  while oldStop > start && newStop > start && source[oldStop - 1]! == target[newStop - 1]! do
    oldStop := oldStop - 1
    newStop := newStop - 1
  if start < oldStop && start < newStop then
    for (i, j) in inner (source.extract start oldStop) (target.extract start newStop) do
      pairs := pairs.push (start + i, start + j)
  for k in [:source.size - oldStop] do
    pairs := pairs.push (oldStop + k, newStop + k)
  return pairs

/-- A shortest edit script for small distances, and pairs of occurrences otherwise. -/
private def matchBlock (source target : Array TextLine) : Array (Nat × Nat) :=
  (myersMatches source target 64).getD (occurrenceMatches source target)

/-- Split two blocks at the lines that are unique on both sides, and match the blocks between them. -/
private def matchAroundUnique (source target : Array TextLine) : Array (Nat × Nat) := Id.run do
  let mut pairs := #[]
  let mut oldStart := 0
  let mut newStart := 0
  for (oldStop, newStop) in (uniqueMatches source target).push (source.size, target.size) do
    let blocks := matchTrimmed (source.extract oldStart oldStop) (target.extract newStart newStop)
      matchBlock
    for (i, j) in blocks do
      pairs := pairs.push (oldStart + i, newStart + j)
    if oldStop < source.size then
      pairs := pairs.push (oldStop, newStop)
    oldStart := oldStop + 1
    newStart := newStop + 1
  return pairs

private def matchLines (source target : Array TextLine) : Array (Nat × Nat) :=
  matchTrimmed source target fun source target =>
    (myersMatches source target 64).getD (matchAroundUnique source target)

namespace Internal

/-- The edits so far and the next line of each side. -/
structure ScriptState where
  edits : Array Edit := #[]
  oldCursor : Nat := 0
  newCursor : Nat := 0

/-- Remove old lines and add new lines up to the given stops. -/
def ScriptState.advance (state : ScriptState) (source target : Array TextLine)
    (oldStop newStop : Nat) : ScriptState :=
  let ⟨edits, oldCursor, newCursor⟩ := state
  let edits := source.foldl (fun edits line => edits.push ⟨.remove, line⟩) edits oldCursor oldStop
  let edits := target.foldl (fun edits line => edits.push ⟨.add, line⟩) edits newCursor newStop
  ⟨edits, oldStop, newStop⟩

/-- Keep a matched line. A pair that goes back or joins unequal lines is ignored. -/
def ScriptState.keep (source target : Array TextLine) (state : ScriptState)
    (pair : Nat × Nat) : ScriptState :=
  let (i, j) := pair
  if state.oldCursor ≤ i && state.newCursor ≤ j then
    match source[i]?, target[j]? with
    | some old, some new =>
      if old == new then
        let ⟨edits, _, _⟩ := state.advance source target i j
        ⟨edits.push ⟨.context, old⟩, i + 1, j + 1⟩
      else state
    | _, _ => state
  else state

/-- The edits that turn `source` into `target` and keep the matched lines. -/
def editScript (source target : Array TextLine) (pairs : Array (Nat × Nat)) : Array Edit :=
  ((pairs.foldl (ScriptState.keep source target) {}).advance source target
    source.size target.size).edits

/-- The finished windows and the one that may still grow. -/
structure WindowState where
  windows : Array (Nat × Nat) := #[]
  current : Option (Nat × Nat) := none

/-- Extend the windows with the edit at index `i`. -/
def WindowState.add (edits : Array Edit) (context : Nat) (state : WindowState) (i : Nat) :
    WindowState :=
  if edits[i]?.all (·.kind == .context) then state else
    let start := i - context
    let stop := min (i + context + 1) edits.size
    match state with
    | ⟨windows, none⟩ => ⟨windows, some (start, stop)⟩
    | ⟨windows, some (previousStart, previousStop)⟩ =>
      if start ≤ previousStop then ⟨windows, some (previousStart, stop)⟩
      else ⟨windows.push (previousStart, previousStop), some (start, stop)⟩

/-- Ranges of edits that hold every change and its context lines. -/
def diffWindows (edits : Array Edit) (context : Nat) : Array (Nat × Nat) :=
  let ⟨windows, current⟩ := edits.size.fold (init := ({} : WindowState))
    fun i _ state => state.add edits context i
  match current with
  | none => windows
  | some window => windows.push window

/-- The hunks so far, and the edits and lines of each side before the next one. -/
structure HunkState where
  hunks : Array Hunk := #[]
  stop : Nat := 0
  oldOffset : Nat := 0
  newOffset : Nat := 0

/-- Append the hunk for a window of edits. The edits since the last window are context lines. -/
def HunkState.add (edits : Array Edit) (state : HunkState) (window : Nat × Nat) : HunkState :=
  let ⟨hunks, previousStop, oldOffset, newOffset⟩ := state
  let (start, stop) := window
  let oldOffset := oldOffset + (start - previousStop)
  let newOffset := newOffset + (start - previousStop)
  let body := edits.extract start stop
  let oldCount := body.countP (·.kind.old)
  let newCount := body.countP (·.kind.new)
  { hunks := hunks.push {
      oldRange := .atOffset oldOffset oldCount
      newRange := .atOffset newOffset newCount
      edits := body
    }
    stop
    oldOffset := oldOffset + oldCount
    newOffset := newOffset + newCount }

/-- The hunks that turn `source` into `target`; none when the texts are equal. -/
def diffHunks (source target : Array TextLine) (pairs : Array (Nat × Nat)) (context : Nat) :
    Array Hunk :=
  let edits := editScript source target pairs
  ((diffWindows edits context).foldl (HunkState.add edits) {}).hunks

/-- A patch with the given header labels, which the caller has checked. -/
def diffWith (source target oldFile newFile : String) (pairs : Array (Nat × Nat))
    (context : Nat) : Patch :=
  let hunks := diffHunks (splitText source) (splitText target) pairs context
  if hunks.isEmpty then .empty else .file ⟨oldFile, newFile, #[]⟩ hunks

end Internal

/-- Generate a unified patch between two texts of a file, with three context lines by default. Every result passes `Patch.validate`. Use `diff?` for labels from outside the program and for `/dev/null`. -/
def diff (source target : String) (oldFile : FileLabel := { value := "a/file" })
    (newFile : FileLabel := { value := "b/file" }) (context : Nat := 3) : Patch :=
  diffWith source target oldFile.value newFile.value
    (matchLines (splitText source) (splitText target)) context

/-- Generate a unified patch with labels checked at run time. `/dev/null` marks a missing file, so the text of that side must be empty. -/
def diff? (source target : String) (oldFile newFile : String) (context : Nat := 3) :
    Except Error Patch := do
  validateLabels oldFile newFile
  if oldFile == "/dev/null" && source != "" then
    throw (.file "a creation patch requires empty source text")
  if newFile == "/dev/null" && target != "" then
    throw (.file "a deletion patch must produce empty text")
  return diffWith source target oldFile newFile
    (matchLines (splitText source) (splitText target)) context

private def locate (input : Array TextLine) (hunk : Hunk) (cursor radius : Nat) :
    Except String Nat := do
  let expected := hunk.oldRange.offset
  let old := (hunk.edits.filter (·.kind.old)).map (·.line)
  let isMatch (i : Nat) := cursor ≤ i && i + old.size ≤ input.size &&
    (old.isEmpty || input[i]! == old[0]!) && input.extract i (i + old.size) == old
  if isMatch expected then return expected
  if old.isEmpty then throw "cannot relocate an insertion without context"
  let mut found := none
  for i in [max cursor (expected - radius):min input.size (expected + radius) + 1] do
    if isMatch i then
      if let some other := found then
        throw s!"ambiguous relocation: source lines {other + 1} and {i + 1} both match"
      found := some i
  let some offset := found
    | throw s!"no matching old lines within {radius} lines of source line {expected + 1}"
  return offset

/-- Prefer exact coordinates, otherwise require one complete match within the radius.
    Validate original coordinates before shifting both sides and replaying strictly. -/
def applyRelocated (patch : Patch) (source : String) (radius : Nat) : Except Error String := do
  if radius == 0 then return ← apply patch source
  let .file header hunks := patch | return source
  patch.validate
  let input := splitText source
  let mut adjusted := #[]
  let mut oldEnd := 0
  let mut newEnd := 0
  let mut cursor := 0
  let mut output := 0
  for hunk in hunks do
    let index := adjusted.size + 1
    let old := hunk.oldRange
    let new := hunk.newRange
    if old.offset < oldEnd || new.offset != newEnd + (old.offset - oldEnd) then
      throw (.apply index "overlapping or inconsistent original hunk coordinates")
    let offset ← (locate input hunk cursor radius).mapError (.apply index)
    let target := output + (offset - cursor)
    adjusted := adjusted.push { hunk with
      oldRange := .atOffset offset old.count
      newRange := .atOffset target new.count }
    cursor := offset + old.count
    output := target + new.count
    oldEnd := old.offset + old.count
    newEnd := new.offset + new.count
  apply (.file header adjusted) source

/-- One source per section in patch order. An error exposes no partial results. -/
def applyMany (files : Array Patch) (sources : Array String) (radius : Nat := 0) :
    Except Error (Array String) := do
  if files.size != sources.size then
    throw (.file s!"expected {files.size} source texts, got {sources.size}")
  let mut results := #[]
  for patch in files, source in sources do
    let result ← (applyRelocated patch source radius).mapError fun err =>
      .file s!"file {results.size + 1}: {err}"
    results := results.push result
  return results

/-- Merged text and the number of generated conflict blocks. -/
structure MergeResult where
  text : String
  conflicts : Nat := 0
  deriving BEq, Repr

namespace Internal

/-- Resolve agreement and unilateral changes, both for entire texts and for regions. -/
def resolve (base ours theirs : String) : Option String :=
  if ours = theirs then some ours
  else if ours = base then some theirs
  else if theirs = base then some ours
  else none

private def finishLine (s : String) : String :=
  if s.isEmpty || s.endsWith "\n" then s else s ++ "\n"

def mergeRegion (base ours theirs : String) : MergeResult :=
  match resolve base ours theirs with
  | some text => ⟨text, 0⟩
  | none =>
    ⟨"<<<<<<< ours\n" ++ finishLine ours ++ "=======\n" ++ finishLine theirs ++ ">>>>>>> theirs\n", 1⟩

private structure Change where
  start : Nat
  stop : Nat
  ours : Bool
  replacement : Array TextLine
  deriving Inhabited

private def changes (base side : Array TextLine) (ours : Bool) : Array Change :=
  (diffHunks base side (matchLines base side) 0).map fun h =>
    let start := h.oldRange.offset
    ⟨start, start + h.oldRange.count, ours, (h.edits.filter (·.kind.new)).map (·.line)⟩

private def projectRegion (base : Array TextLine) (group : Array Change)
    (start stop : Nat) (ours : Bool) : String := Id.run do
  let mut lines := #[]
  let mut cursor := start
  for change in group do
    if change.ours == ours then
      lines := lines ++ base.extract cursor change.start ++ change.replacement
      cursor := change.stop
  return joinText (lines ++ base.extract cursor stop)

/-- A proposed alignment of the three texts. -/
structure Region where
  base : String
  ours : String
  theirs : String

def project (regions : List Region) (side : Region → String) : String :=
  regions.foldl (fun text r => text ++ side r) ""

def Region.result (r : Region) : MergeResult := mergeRegion r.base r.ours r.theirs

def renderRegions (regions : List Region) : MergeResult :=
  ⟨project regions (·.result.text), regions.foldl (fun n r => n + r.result.conflicts) 0⟩

/-- Group transitively overlapping base intervals. Insertions precede replacements
    at the same boundary and compete with other insertions at that point. -/
def align (base ours theirs : Array TextLine) : List Region := Id.run do
  let edits := (changes base ours true ++ changes base theirs false).qsort fun a b =>
    a.start < b.start || (a.start == b.start && a.stop < b.stop)
  let mut cursor := 0
  let mut i := 0
  let mut regions : Array Region := #[]
  while i < edits.size do
    let first := i
    let start := edits[i]!.start
    let mut stop := edits[i]!.stop
    let mut unterminated := !canAppend edits[i]!.replacement
    i := i + 1
    while i < edits.size do
      let next := edits[i]!
      -- Appending after a removed final LF would fuse unrelated lines.
      if next.start ≥ stop && !(start == stop && next.stop == start) &&
          !(unterminated && next.start == stop) then break
      unterminated := unterminated || !canAppend next.replacement
      stop := max stop next.stop
      i := i + 1
    let group := edits.extract first i
    if cursor < start then
      let gap := joinText (base.extract cursor start)
      regions := regions.push ⟨gap, gap, gap⟩
    regions := regions.push ⟨joinText (base.extract start stop),
      projectRegion base group start stop true, projectRegion base group start stop false⟩
    cursor := stop
  if cursor < base.size then
    let gap := joinText (base.extract cursor base.size)
    regions := regions.push ⟨gap, gap, gap⟩
  return regions.toList

/-- Check the alignment independently of the diff matcher. Fall back to one
    whole-file region if any projection would lose or duplicate input. -/
def mergePlan (base ours theirs : String) : List Region :=
  let whole := [Region.mk base ours theirs]
  if (resolve base ours theirs).isSome then whole else
    let rs := align (splitText base) (splitText ours) (splitText theirs)
    if project rs Region.base = base ∧ project rs Region.ours = ours ∧
        project rs Region.theirs = theirs then rs else whole

end Internal

/-- Three-way line merge with localized conflict markers. -/
def merge (base ours theirs : String) : MergeResult :=
  renderRegions (mergePlan base ours theirs)

end Leansplice
