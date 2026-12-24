import Leansplice.Proofs

namespace Model

open Leansplice Leansplice.Internal

/-- Lines of short texts, so that random texts share lines. Text after `open` continues its line. -/
inductive Piece where
  | a
  | b
  | blank
  | open

def Piece.string : Piece → String
  | .a => "a\n"
  | .b => "b\n"
  | .blank => "\n"
  | .open => "c"

def text (pieces : List Piece) : String :=
  String.join (pieces.map Piece.string)

/-- Any list of matched lines gives a valid and correct patch. -/
theorem anyPairs_ok (source target : List Piece) (pairs : List (Nat × Nat)) (context : Fin 3) :
    (diffWith (text source) (text target) "a" "b" pairs.toArray context.val).validate = .ok () ∧
      apply (diffWith (text source) (text target) "a" "b" pairs.toArray context.val)
        (text source) = .ok (text target) :=
  diffWith_ok _ _ _ _ _ _ rfl (by simp) (by simp)

/-- Pairs at a fixed distance, so that the equal ones give several hunks. -/
def shifted (count shift : Nat) : Array (Nat × Nat) :=
  ((List.range count).map fun i => (i, i + shift)).toArray

theorem shiftedPairs_ok (source target : List Piece) (shift context : Fin 3) :
    apply (diffWith (text source) (text target) "a" "b" (shifted source.length shift.val)
      context.val) (text source) = .ok (text target) :=
  (diffWith_ok _ _ _ _ _ _ rfl (by simp) (by simp)).2

end Model
