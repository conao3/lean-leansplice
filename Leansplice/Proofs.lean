import Leansplice

namespace Leansplice

open Internal

/-- The offset of a range built from an offset is that offset. -/
theorem LineRange.offset_atOffset (offset count : Nat) :
    (LineRange.atOffset offset count).offset = offset := by
  by_cases h : count = 0 <;> simp [LineRange.atOffset, LineRange.offset, h]

/-- A range built from an offset and a count has that count. -/
theorem LineRange.count_atOffset (offset count : Nat) :
    (LineRange.atOffset offset count).count = count := rfl

/-- Every range that a valid hunk can hold is determined by its offset and count. -/
theorem LineRange.atOffset_offset (range : LineRange) (h : range.count = 0 ∨ 0 < range.start) :
    LineRange.atOffset range.offset range.count = range := by
  obtain ⟨start, count⟩ := range
  by_cases hc : count = 0
  · simp [LineRange.atOffset, LineRange.offset, hc]
  · have : 0 < start := by simpa [hc] using h
    simp [LineRange.atOffset, LineRange.offset, hc]
    omega

namespace Internal

theorem joinText_push (lines : Array TextLine) (line : TextLine) :
    joinText (lines.push line) = appendLine (joinText lines) line := by
  simp [joinText]

theorem joinText_linesOfPieces (pieces : List String) (lines : Array TextLine) :
    joinText (linesOfPieces lines pieces) = joinText lines ++ "\n".intercalate pieces := by
  fun_induction linesOfPieces lines pieces with
  | case1 lines => simp
  | case2 lines last h => simp_all
  | case3 lines last h => simp [joinText_push, appendLine]
  | case4 lines piece rest hrest ih =>
    rw [ih, joinText_push, String.intercalate_cons_of_ne_nil (by simpa using hrest)]
    simp [appendLine, String.push_eq_append, String.append_assoc]

theorem pieces_eq (text : String) :
    (text.split '\n').toList.map (·.copy) = (text.toList.splitOn '\n').map String.ofList :=
  String.toList_split_char

/-- Splitting a text into lines loses nothing. -/
theorem joinText_splitText (text : String) : joinText (splitText text) = text := by
  rw [splitText, joinText_linesOfPieces, pieces_eq]
  apply String.toList_injective
  simp [joinText, String.toList_intercalate, List.map_map, Function.comp_def,
    List.intercalate_splitOn]

/-- Every line but the last has an LF. -/
def Linked (lines : List TextLine) : Prop :=
  ∀ before line after, lines = before ++ line :: after → after ≠ [] → line.terminated = true

/-- A line that a hunk can hold: no LF in the text, and text or an LF. -/
def ValidLine (line : TextLine) : Prop :=
  (line.text.contains '\n' || (!line.terminated && line.text == "")) = false

theorem Linked.canAppend {lines : List TextLine} (h : Linked lines) {before after : List TextLine}
    {line : TextLine} (split : lines = before ++ line :: after) :
    canAppend before.toArray = true := by
  rcases List.eq_nil_or_concat before with rfl | ⟨init, last, rfl⟩
  · simp [Internal.canAppend]
  · have := h init last (line :: after) (by simp [split]) (by simp)
    simp [Internal.canAppend, this]

theorem Linked.canAppend_infix {lines : List TextLine} (h : Linked lines)
    {start before after : List TextLine} {line : TextLine}
    (split : lines = start ++ before ++ line :: after) :
    Internal.canAppend before.toArray = true := by
  rcases List.eq_nil_or_concat before with rfl | ⟨init, last, rfl⟩
  · simp [Internal.canAppend]
  · have := h (start ++ init) last (line :: after) (by simp [split]) (by simp)
    simp [Internal.canAppend, this]

theorem toList_linesOfPieces (pieces : List String) (lines : Array TextLine)
    (clean : ∀ piece ∈ pieces, piece.contains '\n' = false)
    (valid : ∀ line ∈ lines.toList, ValidLine line)
    (terminated : ∀ line ∈ lines.toList, line.terminated = true) :
    (∀ line ∈ (linesOfPieces lines pieces).toList, ValidLine line) ∧
      Linked (linesOfPieces lines pieces).toList := by
  have linked : ∀ xs : List TextLine, (∀ line ∈ xs, line.terminated = true) → Linked xs := by
    intro xs h before line after split _
    exact h line (by simp [split])
  fun_induction linesOfPieces lines pieces with
  | case1 lines => exact ⟨valid, linked _ terminated⟩
  | case2 lines last h => exact ⟨valid, linked _ terminated⟩
  | case3 lines last h =>
    refine ⟨?_, ?_⟩
    · intro line mem
      simp only [Array.toList_push, List.mem_append, List.mem_singleton] at mem
      rcases mem with mem | rfl
      · exact valid line mem
      · have := clean last (by simp)
        exact Bool.or_eq_false_iff.mpr ⟨this, by simpa using h⟩
    · intro before line after split nonempty
      obtain ⟨init, x, rfl⟩ := (List.eq_nil_or_concat after).resolve_left nonempty
      have : lines.toList = before ++ line :: init := by
        rw [Array.toList_push, List.concat_eq_append, ← List.cons_append, ← List.append_assoc]
          at split
        exact (List.append_inj' split rfl).1
      exact terminated line (by simp [this])
  | case4 lines piece rest _ ih =>
    apply ih
    · intro p hp; exact clean p (by simp [hp])
    · intro line mem
      simp only [Array.toList_push, List.mem_append, List.mem_singleton] at mem
      rcases mem with mem | rfl
      · exact valid line mem
      · have := clean piece (by simp)
        exact Bool.or_eq_false_iff.mpr ⟨this, rfl⟩
    · intro line mem
      simp only [Array.toList_push, List.mem_append, List.mem_singleton] at mem
      rcases mem with mem | rfl
      · exact terminated line mem
      · rfl

theorem not_mem_of_mem_splitOn (c : Char) (chars : List Char) :
    ∀ piece ∈ chars.splitOn c, c ∉ piece := by
  induction chars with
  | nil => simp [List.splitOn_nil]
  | cons x xs ih =>
    rw [List.splitOn_cons_eq_ite_modifyHead]
    split
    · simpa using ih
    · rename_i h
      cases hs : xs.splitOn c with
      | nil => simp
      | cons head tail =>
        rw [hs] at ih
        intro piece mem
        simp only [List.modifyHead_cons, List.mem_cons] at mem
        rcases mem with rfl | mem
        · have fresh := ih head (by simp)
          have differs : ¬x = c := by simpa using h
          simp only [List.mem_cons, not_or]
          exact ⟨fun e => differs e.symm, fresh⟩
        · exact ih piece (by simp [mem])

/-- The lines of a text can be hunk lines, and only the last one can lack an LF. -/
theorem splitText_wellFormed (text : String) :
    (∀ line ∈ (splitText text).toList, ValidLine line) ∧ Linked (splitText text).toList := by
  apply toList_linesOfPieces
  · intro piece mem
    rw [pieces_eq] at mem
    obtain ⟨chars, hchars, rfl⟩ := List.mem_map.mp mem
    have := not_mem_of_mem_splitOn '\n' _ chars hchars
    simpa [String.contains_char_eq] using this
  · simp
  · simp

theorem old_context : EditKind.context.old = true := rfl
theorem old_remove : EditKind.remove.old = true := rfl
theorem old_add : EditKind.add.old = false := rfl
theorem new_context : EditKind.context.new = true := rfl
theorem new_remove : EditKind.remove.new = false := rfl
theorem new_add : EditKind.add.new = true := rfl

attribute [local simp] old_context old_remove old_add new_context new_remove new_add

/-- The lines that a list of edits reads. -/
def oldLines (edits : List Edit) : List TextLine :=
  (edits.filter (·.kind.old)).map (·.line)

/-- The lines that a list of edits writes. -/
def newLines (edits : List Edit) : List TextLine :=
  (edits.filter (·.kind.new)).map (·.line)

theorem oldLines_append (a b : List Edit) : oldLines (a ++ b) = oldLines a ++ oldLines b := by
  simp [oldLines]

theorem newLines_append (a b : List Edit) : newLines (a ++ b) = newLines a ++ newLines b := by
  simp [newLines]

theorem oldLines_cons (e : Edit) (b : List Edit) :
    oldLines (e :: b) = (if e.kind.old then [e.line] else []) ++ oldLines b := by
  by_cases h : e.kind.old <;> simp [oldLines, h]

theorem newLines_cons (e : Edit) (b : List Edit) :
    newLines (e :: b) = (if e.kind.new then [e.line] else []) ++ newLines b := by
  by_cases h : e.kind.new <;> simp [newLines, h]

theorem oldLines_map (kind : EditKind) (lines : List TextLine) :
    oldLines (lines.map (Edit.mk kind)) = if kind.old then lines else [] := by
  induction lines with
  | nil => simp [oldLines]
  | cons line rest ih => cases kind <;> simp_all [oldLines_cons]

theorem newLines_map (kind : EditKind) (lines : List TextLine) :
    newLines (lines.map (Edit.mk kind)) = if kind.new then lines else [] := by
  induction lines with
  | nil => simp [newLines]
  | cons line rest ih => cases kind <;> simp_all [newLines_cons]

theorem foldl_push_kind (kind : EditKind) (lines : Array TextLine) (edits : Array Edit)
    (start stop : Nat) :
    (lines.foldl (fun edits line => edits.push ⟨kind, line⟩) edits start stop).toList =
      edits.toList ++ ((lines.toList.take stop).drop start).map (Edit.mk kind) := by
  rw [Array.foldl_eq_foldl_extract, ← Array.foldl_toList]
  simp only [Array.toList_extract, List.extract_eq_take_drop]
  rw [List.drop_take]
  generalize (lines.toList.drop start).take _ = rest
  induction rest generalizing edits with
  | nil => simp
  | cons line rest ih => simp_all

/-- The edits so far read and write exactly the lines before the cursors. -/
structure ScriptInvariant (source target : Array TextLine) (state : ScriptState) : Prop where
  old : oldLines state.edits.toList = source.toList.take state.oldCursor
  new : newLines state.edits.toList = target.toList.take state.newCursor

theorem take_append_drop_take (xs : List α) {i j : Nat} (h : i ≤ j) :
    xs.take i ++ (xs.take j).drop i = xs.take j := by
  have : xs.take i = (xs.take j).take i := by simp [List.take_take, Nat.min_eq_left h]
  rw [this, List.take_append_drop]

theorem ScriptInvariant.advance {source target : Array TextLine} {state : ScriptState}
    (inv : ScriptInvariant source target state) {oldStop newStop : Nat}
    (hold : state.oldCursor ≤ oldStop) (hnew : state.newCursor ≤ newStop) :
    ScriptInvariant source target (state.advance source target oldStop newStop) := by
  constructor
  · simp only [ScriptState.advance, foldl_push_kind, oldLines_append, inv.old, oldLines_map]
    simpa using take_append_drop_take source.toList hold
  · simp only [ScriptState.advance, foldl_push_kind, newLines_append, inv.new, newLines_map]
    simpa using take_append_drop_take target.toList hnew

theorem ScriptInvariant.keep {source target : Array TextLine} {state : ScriptState}
    (inv : ScriptInvariant source target state) (pair : Nat × Nat) :
    ScriptInvariant source target (state.keep source target pair) := by
  obtain ⟨i, j⟩ := pair
  simp only [ScriptState.keep]
  split
  · rename_i h
    split
    · rename_i old new hi hj
      split
      · rename_i heq
        have heq : old = new := by simpa using heq
        subst heq
        simp only [Bool.and_eq_true, decide_eq_true_eq] at h
        have next := inv.advance h.1 h.2
        constructor
        · have := next.old
          simp only [ScriptState.advance] at this ⊢
          simp only [Array.toList_push, oldLines_append, this]
          simp [show oldLines [⟨.context, old⟩] = [old] from rfl, List.take_add_one, hi]
        · have := next.new
          simp only [ScriptState.advance] at this ⊢
          simp only [Array.toList_push, newLines_append, this]
          simp [show newLines [⟨.context, old⟩] = [old] from rfl, List.take_add_one, hj]
      · exact inv
    · exact inv
  · exact inv

theorem ScriptState.keep_le {source target : Array TextLine} {state : ScriptState}
    (h : state.oldCursor ≤ source.size ∧ state.newCursor ≤ target.size) (pair : Nat × Nat) :
    (state.keep source target pair).oldCursor ≤ source.size ∧
      (state.keep source target pair).newCursor ≤ target.size := by
  obtain ⟨i, j⟩ := pair
  simp only [ScriptState.keep]
  split
  · split
    · rename_i old new hi hj
      split
      · have := (Array.getElem?_eq_some_iff.mp hi).1
        have := (Array.getElem?_eq_some_iff.mp hj).1
        simp only
        omega
      · exact h
    · exact h
  · exact h

/-- For any list of matched lines, the edits read the source and write the target. -/
theorem editScript_sound (source target : Array TextLine) (pairs : Array (Nat × Nat)) :
    oldLines (editScript source target pairs).toList = source.toList ∧
      newLines (editScript source target pairs).toList = target.toList := by
  have main : ∀ (pairs : List (Nat × Nat)) (state : ScriptState),
      ScriptInvariant source target state →
      state.oldCursor ≤ source.size ∧ state.newCursor ≤ target.size →
      ScriptInvariant source target (pairs.foldl (ScriptState.keep source target) state) ∧
      (pairs.foldl (ScriptState.keep source target) state).oldCursor ≤ source.size ∧
      (pairs.foldl (ScriptState.keep source target) state).newCursor ≤ target.size := by
    intro pairs
    induction pairs with
    | nil => intro state inv le; exact ⟨inv, le⟩
    | cons pair rest ih => intro state inv le; exact ih _ (inv.keep pair) (ScriptState.keep_le le pair)
  obtain ⟨inv, hold, hnew⟩ := main pairs.toList {} ⟨by simp [oldLines], by simp [newLines]⟩ (by simp)
  have final := inv.advance hold hnew
  have old := final.old
  have new := final.new
  rw [Array.foldl_toList] at old new
  exact ⟨old.trans (List.take_of_length_le (by simp [ScriptState.advance])),
    new.trans (List.take_of_length_le (by simp [ScriptState.advance]))⟩

/-- An edit that does not change its line. -/
def IsContext (edit : Edit) : Prop := edit.kind = .context

theorem lines_of_context {edits : List Edit} (h : ∀ edit ∈ edits, IsContext edit) :
    oldLines edits = edits.map (·.line) ∧ newLines edits = edits.map (·.line) := by
  induction edits with
  | nil => simp [oldLines, newLines]
  | cons edit rest ih =>
    have kind : edit.kind = .context := h edit (by simp)
    have := ih fun e he => h e (by simp [he])
    simp [oldLines_cons, newLines_cons, kind, this]

/-- Windows in order that leave only context lines before `stop` uncovered. -/
inductive Cover (edits : List Edit) : List (Nat × Nat) → Nat → Prop
  | nil : Cover edits [] 0
  | snoc {windows previous start stop} :
      Cover edits windows previous → previous ≤ start → start ≤ stop → stop ≤ edits.length →
      (∀ edit ∈ (edits.take start).drop previous, IsContext edit) →
      (∃ edit ∈ (edits.take stop).drop start, ¬IsContext edit) →
      Cover edits (windows ++ [(start, stop)]) stop

theorem mem_slice {xs : List α} {x : α} {start stop : Nat} :
    x ∈ (xs.take stop).drop start ↔ ∃ i, start ≤ i ∧ i < stop ∧ xs[i]? = some x := by
  rw [List.mem_iff_getElem?]
  constructor
  · rintro ⟨i, h⟩
    rw [List.getElem?_drop, List.getElem?_take] at h
    split at h
    · exact ⟨start + i, by omega, by omega, h⟩
    · simp at h
  · rintro ⟨i, h₁, h₂, h⟩
    refine ⟨i - start, ?_⟩
    rw [List.getElem?_drop, List.getElem?_take]
    rw [ite_eq_left (by omega), show start + (i - start) = i by omega]
    exact h

/-- What the windows hold after reading the first `read` edits. -/
def WindowInvariant (edits : List Edit) (context read : Nat) (state : WindowState) : Prop :=
  match state.current with
  | none =>
    state.windows = #[] ∧ ∀ i edit, i < read → edits[i]? = some edit → IsContext edit
  | some (start, stop) =>
    stop ≤ read + context ∧ Cover edits (state.windows.toList ++ [(start, stop)]) stop ∧
      ∀ i edit, stop ≤ i → i < read → edits[i]? = some edit → IsContext edit

theorem Cover.last {edits : List Edit} {windows : List (Nat × Nat)} {start stop final : Nat}
    (h : Cover edits (windows ++ [(start, stop)]) final) :
    ∃ previous, Cover edits windows previous ∧ previous ≤ start ∧ start ≤ stop ∧
      stop ≤ edits.length ∧ final = stop ∧
      (∀ edit ∈ (edits.take start).drop previous, IsContext edit) ∧
      (∃ edit ∈ (edits.take stop).drop start, ¬IsContext edit) := by
  generalize hw : windows ++ [(start, stop)] = all at h
  cases h with
  | nil => simp at hw
  | snoc cover h₁ h₂ h₃ gap change =>
    obtain ⟨rfl, heq⟩ := List.append_inj' hw rfl
    simp only [List.cons.injEq, Prod.mk.injEq, and_true] at heq
    obtain ⟨rfl, rfl⟩ := heq
    exact ⟨_, cover, h₁, h₂, h₃, rfl, gap, change⟩

theorem WindowInvariant.add {edits : Array Edit} {context read : Nat} {state : WindowState}
    (inv : WindowInvariant edits.toList context read state) (h : read < edits.size) :
    WindowInvariant edits.toList context (read + 1) (state.add edits context read) := by
  have hget : edits.toList[read]? = some edits[read] := by simp [h]
  simp only [WindowState.add]
  split
  · rename_i hctx
    have hctx : IsContext edits[read] := by
      have : (edits[read].kind == .context) = true := by simpa [h] using hctx
      revert this
      unfold IsContext
      cases edits[read].kind <;> simp <;> decide
    have step : ∀ i edit, i < read + 1 → ¬i < read → edits.toList[i]? = some edit →
        IsContext edit := by
      intro i edit hi hn he
      obtain rfl : i = read := by omega
      rw [hget] at he
      exact Option.some.inj he ▸ hctx
    unfold WindowInvariant at inv ⊢
    split at inv
    · refine ⟨inv.1, fun i edit hi he => ?_⟩
      by_cases hn : i < read
      · exact inv.2 i edit hn he
      · exact step i edit hi hn he
    · refine ⟨by omega, inv.2.1, fun i edit hs hi he => ?_⟩
      by_cases hn : i < read
      · exact inv.2.2 i edit hs hn he
      · exact step i edit hi hn he
  · rename_i hctx
    have change : ¬IsContext edits[read] := by
      intro hc
      apply hctx
      simp only [IsContext] at hc
      simp [h, hc]
      rfl
    have size : edits.toList.length = edits.size := by simp
    have changed : ∀ start, start ≤ read →
        ∃ edit ∈ (edits.toList.take (min (read + context + 1) edits.size)).drop start,
          ¬IsContext edit := fun start hs =>
      ⟨edits[read], mem_slice.mpr ⟨read, hs, by omega, hget⟩, change⟩
    obtain ⟨windows, current⟩ := state
    cases current with
    | none =>
      obtain ⟨hw, before⟩ := inv
      simp only at hw
      subst hw
      refine ⟨by omega, Cover.snoc .nil (by omega) (by omega) (by omega) ?_ (changed _ (by omega)), ?_⟩
      · intro edit mem
        obtain ⟨i, _, hi, he⟩ := mem_slice.mp mem
        exact before i edit (by omega) he
      · intro i edit h₁ h₂ he
        omega
    | some window =>
      obtain ⟨previousStart, previousStop⟩ := window
      obtain ⟨bound, cover, after⟩ := inv
      obtain ⟨previous, inner, h₁, h₂, h₃, _, gap, inside⟩ := cover.last
      simp only
      split
      · refine ⟨by omega, ?_, fun i edit h₁ h₂ he => by omega⟩
        obtain ⟨edit, mem, hne⟩ := inside
        obtain ⟨i, hi₁, hi₂, he⟩ := mem_slice.mp mem
        exact Cover.snoc inner h₁ (by omega) (by omega) gap
          ⟨edit, mem_slice.mpr ⟨i, hi₁, by omega, he⟩, hne⟩
      · refine ⟨by omega, ?_, fun i edit h₁ h₂ he => by omega⟩
        simp only [Array.toList_push]
        refine Cover.snoc cover (by omega) (by omega) (by omega) ?_ (changed _ (by omega))
        intro edit mem
        obtain ⟨i, hi₁, hi₂, he⟩ := mem_slice.mp mem
        exact after i edit hi₁ (by omega) he

/-- The windows cover every change. -/
theorem diffWindows_cover (edits : Array Edit) (context : Nat) :
    ∃ stop, Cover edits.toList (diffWindows edits context).toList stop ∧
      ∀ edit ∈ edits.toList.drop stop, IsContext edit := by
  have main : ∀ read, (h : read ≤ edits.size) → WindowInvariant edits.toList context read
      (read.fold (init := ({} : WindowState)) fun i _ state => state.add edits context i) := by
    intro read
    induction read with
    | zero => intro _; simp [WindowInvariant]
    | succ read ih =>
      intro h
      rw [Nat.fold_succ]
      exact (ih (by omega)).add (by omega)
  have inv := main edits.size (by omega)
  simp only [diffWindows]
  generalize edits.size.fold (init := ({} : WindowState)) _ = state at inv ⊢
  obtain ⟨windows, current⟩ := state
  cases current with
  | none =>
    obtain ⟨hw, before⟩ := inv
    simp only at hw
    subst hw
    refine ⟨0, .nil, fun edit mem => ?_⟩
    obtain ⟨i, he⟩ := List.mem_iff_getElem?.mp mem
    have := (List.getElem?_eq_some_iff.mp he).1
    exact before i edit (by simpa using this) (by simpa using he)
  | some window =>
    obtain ⟨start, stop⟩ := window
    obtain ⟨_, cover, after⟩ := inv
    refine ⟨stop, by simpa using cover, fun edit mem => ?_⟩
    obtain ⟨i, he⟩ := List.mem_iff_getElem?.mp mem
    rw [List.getElem?_drop] at he
    have := (List.getElem?_eq_some_iff.mp he).1
    exact after (stop + i) edit (by omega) (by simpa using this) he

theorem slice_split (xs : List α) {i j : Nat} (h : i ≤ j) :
    xs.take j = xs.take i ++ (xs.take j).drop i :=
  (take_append_drop_take xs h).symm

/-- A hunk body applies when the source and the output are read and written so far. -/
theorem applyEdits_ok {edits : List Edit} (linked : Linked (newLines edits)) :
    ∀ body before after, edits = before ++ body ++ after →
      body.foldlM (applyEdit (oldLines edits).toArray)
          ⟨(oldLines before).length, (newLines before).toArray⟩ =
        .ok ⟨(oldLines (before ++ body)).length, (newLines (before ++ body)).toArray⟩ := by
  intro body
  induction body with
  | nil => intro before after _; simp; rfl
  | cons edit rest ih =>
    intro before after split
    have split' : edits = (before ++ [edit]) ++ rest ++ after := by simp [split]
    have step : applyEdit (oldLines edits).toArray
        ⟨(oldLines before).length, (newLines before).toArray⟩ edit =
        .ok ⟨(oldLines (before ++ [edit])).length, (newLines (before ++ [edit])).toArray⟩ := by
      have hold : edit.kind.old = true →
          (oldLines edits).toArray[(oldLines before).length]? = some edit.line := by
        intro h
        simp [split', oldLines_append, oldLines_cons, h]
      have hnew : edit.kind.new = true → canAppend (newLines before).toArray = true := by
        intro h
        exact linked.canAppend (after := newLines (rest ++ after)) (line := edit.line)
          (by simp [split', newLines_append, newLines_cons, h])
      cases ho : edit.kind.old <;> cases hn : edit.kind.new <;>
        simp_all [applyEdit, oldLines_append, newLines_append, oldLines_cons, newLines_cons] <;>
        simp [oldLines, newLines]
    rw [List.foldlM_cons, step]
    have := ih (before ++ [edit]) after split'
    simpa [bind, Except.bind] using this

/-- The state of a hunk body check after some lines. -/
def summary (edits : List Edit) : BodyState where
  oldCount := (oldLines edits).length
  newCount := (newLines edits).length
  oldEnded := !canAppend (oldLines edits).toArray
  newEnded := !canAppend (newLines edits).toArray
  changed := edits.any (·.kind != .context)

theorem canAppend_snoc (lines : List TextLine) (line : TextLine) :
    canAppend (lines ++ [line]).toArray = line.terminated := by
  simp [canAppend]

/-- A slice of well-formed edits passes the hunk body check. -/
theorem validateEdits_ok {edits : List Edit} (valid : ∀ edit ∈ edits, ValidLine edit.line)
    (linkedOld : Linked (oldLines edits)) (linkedNew : Linked (newLines edits)) :
    ∀ body start before after, edits = start ++ before ++ body ++ after →
      body.foldlM BodyState.add (summary before) = .ok (summary (before ++ body)) := by
  intro body
  induction body with
  | nil => intro start before after _; simp; rfl
  | cons edit rest ih =>
    intro start before after split
    have split' : edits = start ++ (before ++ [edit]) ++ rest ++ after := by simp [split]
    have step : (summary before).add edit = .ok (summary (before ++ [edit])) := by
      have hold : edit.kind.old = true → canAppend (oldLines before).toArray = true := by
        intro h
        exact linkedOld.canAppend_infix (start := oldLines start)
          (after := oldLines (rest ++ after)) (line := edit.line)
          (by simp [split', oldLines_append, oldLines_cons, h])
      have hnew : edit.kind.new = true → canAppend (newLines before).toArray = true := by
        intro h
        exact linkedNew.canAppend_infix (start := newLines start)
          (after := newLines (rest ++ after)) (line := edit.line)
          (by simp [split', newLines_append, newLines_cons, h])
      have hvalid := valid edit (by simp [split])
      unfold ValidLine at hvalid
      have oldNil : oldLines [] = [] := rfl
      have newNil : newLines [] = [] := rfl
      rw [BodyState.add, hvalid]
      cases ho : edit.kind.old <;> cases hn : edit.kind.new <;>
        simp_all [summary, oldLines_append, newLines_append, oldLines_cons, newLines_cons,
          canAppend_snoc]
    rw [List.foldlM_cons, step]
    have := ih start (before ++ [edit]) after split'
    simpa [bind, Except.bind] using this

theorem countP_old (edits : List Edit) :
    edits.countP (·.kind.old) = (oldLines edits).length := by
  simp [oldLines, List.countP_eq_length_filter]

theorem countP_new (edits : List Edit) :
    edits.countP (·.kind.new) = (newLines edits).length := by
  simp [newLines, List.countP_eq_length_filter]

theorem applyHunks_snoc (input : Array TextLine) (hunk : Hunk) :
    ∀ (hunks : List Hunk) (index : Nat) (state middle next : ApplyState),
      applyHunks input index state hunks = .ok middle → applyHunk input middle hunk = .ok next →
      applyHunks input index state (hunks ++ [hunk]) = .ok next := by
  intro hunks
  induction hunks with
  | nil => intro index state middle next h₁ h₂; simp_all [applyHunks]
  | cons first rest ih =>
    intro index state middle next h₁ h₂
    simp only [applyHunks, List.cons_append] at h₁ ⊢
    split at h₁
    · simp at h₁
    · exact ih _ _ _ _ h₁ h₂

theorem validateHunks_snoc (header : FileHeader) (hunk : Hunk) :
    ∀ (hunks : List Hunk) (index : Nat), validateHunks header index hunks = .ok () →
      validateFileHunk header hunk = .ok () →
      validateHunks header index (hunks ++ [hunk]) = .ok () := by
  intro hunks
  induction hunks with
  | nil => intro index _ h; simp [validateHunks, h]
  | cons first rest ih =>
    intro index h₁ h₂
    simp only [validateHunks, List.cons_append] at h₁ ⊢
    split at h₁
    · simp at h₁
    · exact ih _ h₁ h₂

/-- The edits of a diff: valid lines whose two sides are well-formed texts. -/
structure WellFormed (edits : List Edit) : Prop where
  valid : ∀ edit ∈ edits, ValidLine edit.line
  linkedOld : Linked (oldLines edits)
  linkedNew : Linked (newLines edits)

/-- `/dev/null` labels only sides without text. -/
structure LabelsFit (header : FileHeader) (edits : List Edit) : Prop where
  old : header.oldFile = "/dev/null" → oldLines edits = []
  new : header.newFile = "/dev/null" → newLines edits = []

/-- The hunks for the windows up to `stop` are valid and apply to the source. -/
structure HunkInvariant (header : FileHeader) (edits : Array Edit) (count stop : Nat)
    (state : HunkState) : Prop where
  reached : state.stop = stop
  size : state.hunks.size = count
  old : state.oldOffset = (oldLines (edits.toList.take stop)).length
  new : state.newOffset = (newLines (edits.toList.take stop)).length
  valid : validateHunks header 1 state.hunks.toList = .ok ()
  applied : applyHunks (oldLines edits.toList).toArray 1 {} state.hunks.toList =
    .ok ⟨(oldLines (edits.toList.take stop)).length, (newLines (edits.toList.take stop)).toArray⟩

theorem HunkInvariant.add {header : FileHeader} {edits : Array Edit} {count previous : Nat}
    {state : HunkState} (inv : HunkInvariant header edits count previous state)
    (wf : WellFormed edits.toList) (fit : LabelsFit header edits.toList) {start stop : Nat}
    (h₁ : previous ≤ start) (h₂ : start ≤ stop) (h₃ : stop ≤ edits.toList.length)
    (gap : ∀ edit ∈ (edits.toList.take start).drop previous, IsContext edit)
    (change : ∃ edit ∈ (edits.toList.take stop).drop start, ¬IsContext edit) :
    HunkInvariant header edits (count + 1) stop (state.add edits (start, stop)) := by
  obtain ⟨hstop, hsize, hold, hnew, hvalid, happlied⟩ := inv
  obtain ⟨hunks, stop', oldOffset, newOffset⟩ := state
  simp only at hstop hsize hold hnew hvalid happlied
  subst hstop
  have splitStart := slice_split edits.toList h₁
  have splitStop := slice_split edits.toList h₂
  have splitAll : edits.toList = edits.toList.take stop ++ edits.toList.drop stop := by simp
  have gapLength : ((edits.toList.take start).drop stop').length = start - stop' := by
    simp only [List.length_drop, List.length_take]
    omega
  have bodyEq : (edits.extract start stop).toList = (edits.toList.take stop).drop start := by
    rw [Array.toList_extract, List.extract_eq_take_drop, List.drop_take]
  have oldCount : (edits.extract start stop).countP (·.kind.old) =
      (oldLines ((edits.toList.take stop).drop start)).length := by
    rw [← Array.countP_toList, bodyEq, countP_old]
  have newCount : (edits.extract start stop).countP (·.kind.new) =
      (newLines ((edits.toList.take stop).drop start)).length := by
    rw [← Array.countP_toList, bodyEq, countP_new]
  generalize hB : (edits.toList.take stop).drop start = body at *
  generalize hG : (edits.toList.take start).drop stop' = between at *
  generalize hC : edits.toList.drop stop = after at *
  generalize hP : edits.toList.take stop' = before at *
  obtain ⟨oldGap, newGap⟩ := lines_of_context gap
  have oldStart : (oldLines (edits.toList.take start)).length = oldOffset + (start - stop') := by
    rw [splitStart, oldLines_append, oldGap]; simp [hold, gapLength]
  have newStart : (newLines (edits.toList.take start)).length = newOffset + (start - stop') := by
    rw [splitStart, newLines_append, newGap]; simp [hnew, gapLength]
  have whole : edits.toList = edits.toList.take start ++ body ++ after := by
    rw [← splitStop]; exact splitAll
  have oldAll : oldLines edits.toList =
      oldLines before ++ between.map (·.line) ++ oldLines body ++ oldLines after := by
    rw [whole, splitStart]; simp [oldLines_append, oldGap]
  have newAll : newLines edits.toList =
      newLines before ++ between.map (·.line) ++ newLines body ++ newLines after := by
    rw [whole, splitStart]; simp [newLines_append, newGap]
  have valid : validateFileHunk header {
      oldRange := .atOffset (oldOffset + (start - stop')) (oldLines body).length
      newRange := .atOffset (newOffset + (start - stop')) (newLines body).length
      edits := edits.extract start stop } = .ok () := by
    have checked := validateEdits_ok wf.valid wf.linkedOld wf.linkedNew body
      (edits.toList.take start) [] after (by simpa using whole)
    have changed : body.any (·.kind != .context) = true := by
      obtain ⟨edit, mem, hne⟩ := change
      refine List.any_eq_true.mpr ⟨edit, mem, ?_⟩
      unfold IsContext at hne
      cases hk : edit.kind <;> first | exact absurd hk hne | rfl
    have hunkOk : validateHunk {
        oldRange := .atOffset (oldOffset + (start - stop')) (oldLines body).length
        newRange := .atOffset (newOffset + (start - stop')) (newLines body).length
        edits := edits.extract start stop } = .ok () := by
      have initial : ({} : BodyState) = summary [] := rfl
      have checked : (edits.extract start stop).foldlM BodyState.add {} = .ok (summary body) := by
        rw [← Array.foldlM_toList, bodyEq]
        exact checked
      have changed : (summary body).changed = true := changed
      have start_ne : ∀ offset count, 0 < count →
          ¬(LineRange.atOffset offset count).start = 0 := by
        intro offset count h
        simp only [LineRange.atOffset, beq_iff_eq]
        split <;> omega
      simp only [validateHunk, checked, bind, Except.bind, pure, Except.pure, changed]
      simp only [summary, LineRange.count_atOffset]
      simpa using ⟨start_ne _ _, start_ne _ _⟩
    have empty : ∀ {all start between body rest : List TextLine} {offset gap : Nat},
        all = start ++ between ++ body ++ rest → offset = start.length → between.length = gap →
        all = [] → LineRange.atOffset (offset + gap) body.length = ⟨0, 0⟩ := by
      intro all start between body rest offset gap split hoffset hgap hnil
      rw [hnil] at split
      simp only [List.nil_eq, List.append_eq_nil_iff] at split
      obtain ⟨⟨⟨rfl, rfl⟩, rfl⟩, rfl⟩ := split
      subst hoffset hgap
      rfl
    have oldZero : header.oldFile = "/dev/null" →
        LineRange.atOffset (oldOffset + (start - stop')) (oldLines body).length = ⟨0, 0⟩ :=
      fun h => empty oldAll hold (by simp [gapLength]) (fit.old h)
    have newZero : header.newFile = "/dev/null" →
        LineRange.atOffset (newOffset + (start - stop')) (newLines body).length = ⟨0, 0⟩ :=
      fun h => empty newAll hnew (by simp [gapLength]) (fit.new h)
    simp only [validateFileHunk, hunkOk, bind, Except.bind, pure, Except.pure]
    have oldOk : (header.oldFile == "/dev/null" &&
        LineRange.atOffset (oldOffset + (start - stop')) (oldLines body).length != ⟨0, 0⟩) =
        false := by
      by_cases h : header.oldFile = "/dev/null"
      · rw [oldZero h]; exact Bool.and_eq_false_iff.mpr (.inr rfl)
      · simp [h]
    have newOk : (header.newFile == "/dev/null" &&
        LineRange.atOffset (newOffset + (start - stop')) (newLines body).length != ⟨0, 0⟩) =
        false := by
      by_cases h : header.newFile = "/dev/null"
      · rw [newZero h]; exact Bool.and_eq_false_iff.mpr (.inr rfl)
      · simp [h]
    simp [oldOk, newOk]
  have applied : applyHunk (oldLines edits.toList).toArray
      ⟨(oldLines before).length, (newLines before).toArray⟩ {
      oldRange := .atOffset (oldOffset + (start - stop')) (oldLines body).length
      newRange := .atOffset (newOffset + (start - stop')) (newLines body).length
      edits := edits.extract start stop } =
      .ok ⟨(oldLines (edits.toList.take stop)).length,
        (newLines (edits.toList.take stop)).toArray⟩ := by
    have body_ok := applyEdits_ok wf.linkedNew body (edits.toList.take start) after whole
    have copied : (newLines before).toArray ++ (oldLines edits.toList).toArray.extract
        (oldLines before).length (oldOffset + (start - stop')) =
        (newLines (edits.toList.take start)).toArray := by
      apply Array.toList_inj.mp
      rw [Array.toList_append, Array.toList_extract, List.extract_eq_take_drop, splitStart,
        newLines_append, newGap, oldAll, hold]
      simp [List.append_assoc, ← gapLength]
    have joins : ((oldLines before).length < oldOffset + (start - stop')) →
        canAppend (newLines before).toArray = true := by
      intro h
      cases hb : between with
      | nil => rw [hb] at gapLength; simp at gapLength; omega
      | cons edit rest =>
        exact wf.linkedNew.canAppend (line := edit.line)
          (after := rest.map (·.line) ++ newLines body ++ newLines after) (by simp [newAll, hb])
    have fits : ¬(oldOffset + (start - stop') + (oldLines body).length >
        (oldLines edits.toList).toArray.size) := by
      simp only [List.size_toArray, oldAll, List.length_append, List.length_map]
      omega
    simp only [applyHunk, LineRange.offset_atOffset, LineRange.count_atOffset]
    rw [ite_eq_right (by omega), ite_eq_right fits]
    have sameOffset : (newOffset + (start - stop') !=
        (newLines before).toArray.size + (oldOffset + (start - stop') - (oldLines before).length)) =
        false := by
      simp only [List.size_toArray, bne_eq_false_iff_eq]
      omega
    have open' : (decide ((oldLines before).length < oldOffset + (start - stop')) &&
        !canAppend (newLines before).toArray) = false := by
      by_cases h : (oldLines before).length < oldOffset + (start - stop')
      · simp [joins h]
      · simp [h]
    simp only [sameOffset, open', copied, ← Array.foldlM_toList, bodyEq]
    rw [← oldStart, splitStop]
    simpa using body_ok
  have bodyOld : (oldLines (edits.toList.take stop)).length =
      oldOffset + (start - stop') + (oldLines body).length := by
    rw [splitStop, oldLines_append, List.length_append, oldStart]
  have bodyNew : (newLines (edits.toList.take stop)).length =
      newOffset + (start - stop') + (newLines body).length := by
    rw [splitStop, newLines_append, List.length_append, newStart]
  simp only [HunkState.add, oldCount, newCount]
  refine ⟨rfl, by simp [hsize], bodyOld.symm, bodyNew.symm, ?_, ?_⟩
  · simpa using validateHunks_snoc header _ _ _ hvalid valid
  · simpa using applyHunks_snoc _ _ _ _ _ _ _ happlied applied

theorem hunks_ok {header : FileHeader} {edits : Array Edit} (wf : WellFormed edits.toList)
    (fit : LabelsFit header edits.toList) {windows : List (Nat × Nat)} {stop : Nat}
    (cover : Cover edits.toList windows stop) :
    HunkInvariant header edits windows.length stop (windows.foldl (HunkState.add edits) {}) := by
  induction cover with
  | nil => exact ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩
  | snoc _ h₁ h₂ h₃ gap change ih =>
    rw [List.foldl_append, List.length_append]
    exact ih.add wf fit h₁ h₂ h₃ gap change

theorem editScript_wellFormed (source target : String) (pairs : Array (Nat × Nat)) :
    WellFormed (editScript (splitText source) (splitText target) pairs).toList := by
  obtain ⟨old, new⟩ := editScript_sound (splitText source) (splitText target) pairs
  refine ⟨fun edit mem => ?_, ?_, ?_⟩
  · cases ho : edit.kind.old
    · have hn : edit.kind.new = true := by revert ho; cases edit.kind <;> simp
      apply (splitText_wellFormed target).1
      rw [← new]
      exact List.mem_map.mpr ⟨edit, List.mem_filter.mpr ⟨mem, hn⟩, rfl⟩
    · apply (splitText_wellFormed source).1
      rw [← old]
      exact List.mem_map.mpr ⟨edit, List.mem_filter.mpr ⟨mem, ho⟩, rfl⟩
  · rw [old]; exact (splitText_wellFormed source).2
  · rw [new]; exact (splitText_wellFormed target).2

/-- The hunks for well-formed edits validate and turn the source into the target. -/
theorem editsPatch_ok (source target oldFile newFile : String) (edits : Array Edit)
    (context : Nat) (wf : WellFormed edits.toList)
    (old : oldLines edits.toList = (splitText source).toList)
    (new : newLines edits.toList = (splitText target).toList)
    (labels : validateLabels oldFile newFile = .ok ())
    (oldMissing : oldFile = "/dev/null" → source = "")
    (newMissing : newFile = "/dev/null" → target = "") (patch : Patch)
    (built : patch =
      let hunks := ((diffWindows edits context).foldl (HunkState.add edits) {}).hunks
      if hunks.isEmpty then .empty else .file ⟨oldFile, newFile, #[]⟩ hunks) :
    patch.validate = .ok () ∧ apply patch source = .ok target := by
  subst built
  have splitEmpty : (splitText "").toList = [] := by
    simp [splitText, linesOfPieces]
  have fit : LabelsFit ⟨oldFile, newFile, #[]⟩ edits.toList :=
    ⟨fun h => by rw [old, oldMissing h, splitEmpty], fun h => by rw [new, newMissing h, splitEmpty]⟩
  obtain ⟨stop, cover, rest⟩ := diffWindows_cover edits context
  have inv := hunks_ok wf fit cover
  rw [Array.foldl_toList] at inv
  generalize (diffWindows edits context).foldl (HunkState.add edits) {} = state at inv ⊢
  dsimp only
  obtain ⟨oldRest, newRest⟩ := lines_of_context rest
  have oldAll : (splitText source).toList =
      oldLines (edits.toList.take stop) ++ (edits.toList.drop stop).map (·.line) := by
    rw [← old, ← oldRest, ← oldLines_append, List.take_append_drop]
  have newAll : (splitText target).toList =
      newLines (edits.toList.take stop) ++ (edits.toList.drop stop).map (·.line) := by
    rw [← new, ← newRest, ← newLines_append, List.take_append_drop]
  by_cases h : state.hunks = #[]
  · have none : (diffWindows edits context).toList = [] := by
      have := inv.size
      rw [h] at this
      exact List.eq_nil_of_length_eq_zero this.symm
    rw [none] at cover
    have start : stop = 0 := by
      generalize hw : ([] : List (Nat × Nat)) = windows at cover
      cases cover with
      | nil => rfl
      | snoc => simp at hw
    subst start
    have same : splitText source = splitText target := by
      apply Array.toList_inj.mp
      rw [oldAll, newAll]
      simp [oldLines, newLines]
    have same : source = target := by
      rw [← joinText_splitText source, same, joinText_splitText]
    simp [h, Patch.validate, apply, same]
  · have nonempty : state.hunks.isEmpty = false := by simpa using h
    have validated : validateFilePatch ⟨oldFile, newFile, #[]⟩ state.hunks = .ok () := by
      simp [validateFilePatch, labels, validatePrelude, nonempty, inv.valid, bind, Except.bind,
        pure, Except.pure, Except.mapError]
    have applied := inv.applied
    rw [old, Array.toArray_toList] at applied
    have sourceEmpty : (oldFile == "/dev/null" && source != "") = false := by
      by_cases h : oldFile = "/dev/null"
      · simp [oldMissing h]
      · simp [h]
    have joins : (decide ((oldLines (edits.toList.take stop)).length < (splitText source).size) &&
        !canAppend (newLines (edits.toList.take stop)).toArray) = false := by
      cases hr : edits.toList.drop stop with
      | nil => simp [← Array.length_toList, oldAll, hr]
      | cons edit rest =>
        have := (splitText_wellFormed target).2.canAppend (line := edit.line)
          (after := rest.map (·.line)) (by rw [newAll, hr]; rfl)
        simp [this]
    have copied : (newLines (edits.toList.take stop)).toArray ++ (splitText source).extract
        (oldLines (edits.toList.take stop)).length (splitText source).size =
        splitText target := by
      apply Array.toList_inj.mp
      rw [Array.toList_append, Array.toList_extract, List.extract_eq_take_drop, newAll,
        ← Array.length_toList, oldAll, List.drop_left, List.length_append, Nat.add_sub_cancel_left,
        List.take_length]
    have targetEmpty : (newFile == "/dev/null" && !(splitText target).isEmpty) = false := by
      by_cases h : newFile = "/dev/null"
      · have : splitText "" = #[] := Array.toList_inj.mp splitEmpty
        simp [newMissing h, this]
      · simp [h]
    simp [nonempty, Patch.validate, apply, applyFile, validated, sourceEmpty, applied, joins,
      copied, targetEmpty, joinText_splitText, bind, Except.bind, pure, Except.pure, Except.map]

/-- For any matched lines and context, a diff validates and turns the source into the target. -/
theorem diffWith_ok (source target oldFile newFile : String) (pairs : Array (Nat × Nat))
    (context : Nat) (labels : validateLabels oldFile newFile = .ok ())
    (oldMissing : oldFile = "/dev/null" → source = "")
    (newMissing : newFile = "/dev/null" → target = "") :
    (diffWith source target oldFile newFile pairs context).validate = .ok () ∧
      apply (diffWith source target oldFile newFile pairs context) source = .ok target := by
  obtain ⟨old, new⟩ := editScript_sound (splitText source) (splitText target) pairs
  exact editsPatch_ok _ _ _ _ _ context (editScript_wellFormed source target pairs) old new labels
    oldMissing newMissing _ rfl

theorem validateLabels_ok (oldFile newFile : FileLabel) :
    validateLabels oldFile.value newFile.value = .ok () := by
  have old := oldFile.isNamed
  have new := newFile.isNamed
  simp only [Bool.and_eq_true, bne_iff_ne, ne_eq] at old new
  simp [validateLabels, old, new, pure, Except.pure]

end Internal

/-- Every generated patch passes validation. -/
theorem validate_diff (source target : String) (oldFile newFile : FileLabel) (context : Nat) :
    (diff source target oldFile newFile context).validate = .ok () := by
  have old := oldFile.isNamed
  have new := newFile.isNamed
  simp only [Bool.and_eq_true, bne_iff_ne, ne_eq] at old new
  exact (diffWith_ok _ _ _ _ _ _ (validateLabels_ok oldFile newFile)
    (absurd · old.2) (absurd · new.2)).1

/-- Applying a generated patch to its source gives its target. -/
theorem apply_diff (source target : String) (oldFile newFile : FileLabel) (context : Nat) :
    apply (diff source target oldFile newFile context) source = .ok target := by
  have old := oldFile.isNamed
  have new := newFile.isNamed
  simp only [Bool.and_eq_true, bne_iff_ne, ne_eq] at old new
  exact (diffWith_ok _ _ _ _ _ _ (validateLabels_ok oldFile newFile)
    (absurd · old.2) (absurd · new.2)).2

/-- A patch from `diff?` passes validation and turns its source into its target. -/
theorem apply_diff? (source target oldFile newFile : String) (context : Nat) (patch : Patch)
    (h : diff? source target oldFile newFile context = .ok patch) :
    patch.validate = .ok () ∧ apply patch source = .ok target := by
  simp only [diff?, bind, Except.bind, pure, Except.pure] at h
  split at h
  · simp at h
  · rename_i labels
    split at h
    · simp at h
    · rename_i oldText
      split at h
      · simp at h
      · rename_i newText
        obtain rfl := Except.ok.inj h
        exact diffWith_ok _ _ _ _ _ _ labels (fun h => by simpa [h] using oldText)
          (fun h => by simpa [h] using newText)

/-- An unchanged side accepts the other side verbatim, including its final LF. -/
theorem merge_base_left (base theirs : String) : merge base base theirs = ⟨theirs, 0⟩ := by
  by_cases h : base = theirs <;> simp [merge, renderRegions, mergePlan, project, Region.result, mergeRegion, resolve, h]

theorem merge_base_right (base ours : String) : merge base ours base = ⟨ours, 0⟩ := by
  by_cases h : ours = base <;> simp [merge, renderRegions, mergePlan, project, Region.result, mergeRegion, resolve, h]

theorem merge_same (base side : String) : merge base side side = ⟨side, 0⟩ := by
  simp [merge, renderRegions, mergePlan, project, Region.result, mergeRegion, resolve]

/-- A conflict requires two distinct changes to the same region. -/
theorem mergeRegion_conflict_iff (base ours theirs : String) :
    (mergeRegion base ours theirs).conflicts = 1 ↔
      ours ≠ theirs ∧ ours ≠ base ∧ theirs ≠ base := by
  unfold mergeRegion resolve
  by_cases a : ours = theirs <;> by_cases b : ours = base <;>
    by_cases c : theirs = base <;> simp_all

/-- Every clean region takes a side verbatim and preserves unilateral edits. -/
theorem mergeRegion_clean (base ours theirs : String)
    (h : (mergeRegion base ours theirs).conflicts = 0) :
    (mergeRegion base ours theirs).text = if ours = base then theirs else ours := by
  unfold mergeRegion resolve at *
  by_cases a : ours = theirs <;> by_cases b : ours = base <;>
    by_cases c : theirs = base <;> simp_all

/-- Every merge partitions all three inputs without loss or duplication. -/
theorem mergePlan_projects (base ours theirs : String) :
    let rs := mergePlan base ours theirs
    project rs Region.base = base ∧ project rs Region.ours = ours ∧
      project rs Region.theirs = theirs := by
  unfold mergePlan
  dsimp only
  split
  · simp [project]
  · split
    · assumption
    · simp [project]

private theorem count_zero (rs : List Region) (n : Nat) :
    rs.foldl (fun total r => total + r.result.conflicts) n = 0 ↔
      n = 0 ∧ ∀ r ∈ rs, r.result.conflicts = 0 := by
  induction rs generalizing n with
  | nil => simp
  | cons r rs ih => simp [ih, Nat.add_eq_zero_iff, and_assoc]

/-- A clean merge is a concatenation of agreeing or one-sided edits.
    The same partition recovers all three inputs. -/
theorem merge_clean_sound (base ours theirs : String)
    (h : (merge base ours theirs).conflicts = 0) :
    ∃ rs : List Region, project rs Region.base = base ∧ project rs Region.ours = ours ∧
      project rs Region.theirs = theirs ∧
      (∀ r ∈ rs, r.ours = r.theirs ∨ r.ours = r.base ∨ r.theirs = r.base) ∧
      (merge base ours theirs).text =
        project rs (fun r => if r.ours = r.base then r.theirs else r.ours) := by
  let rs := mergePlan base ours theirs
  have clean := ((count_zero rs 0).mp h).2
  obtain ⟨a, b, c⟩ := mergePlan_projects base ours theirs
  refine ⟨rs, a, b, c, ?_, ?_⟩
  · intro r hr
    by_cases x : r.ours = r.theirs
    · exact .inl x
    by_cases y : r.ours = r.base
    · exact .inr (.inl y)
    by_cases z : r.theirs = r.base
    · exact .inr (.inr z)
    have bad : r.result.conflicts = 1 := (mergeRegion_conflict_iff ..).mpr ⟨x, y, z⟩
    rw [clean r hr] at bad
    contradiction
  · change project rs (·.result.text) = _
    have eq (f : Region → String) :
        project rs f = (rs.map f).foldl (· ++ ·) "" := by
      simp [project, List.foldl_map]
    rw [eq, eq]
    congr 1
    apply List.map_congr_left
    intro r hr
    exact mergeRegion_clean _ _ _ (clean r hr)

end Leansplice
