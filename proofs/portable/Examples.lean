import XuastcLaws

/-! A deliberately tiny example for agents attaching contracts to real code.
Only cursor movement is modeled. No compressed data is interpreted. -/
set_option autoImplicit false
namespace XuastcExamples
open XuastcLaws

structure Request where
  capacity : Nat
  pos : Nat
  width : Nat

def movement : Contract Request Nat where
  valid q := q.pos + q.width ≤ q.capacity
  result q next := next = q.pos + q.width

/-- This computation uses the subtraction form common in fixed-width code. -/
def advance (q : Request) : Option Nat :=
  if q.pos ≤ q.capacity ∧ q.width ≤ q.capacity-q.pos then some (q.pos+q.width)
  else none

theorem advance_certified : movement.Implements advance where
  sound := by
    intro q next ok
    unfold advance at ok
    split at ok
    · exact ⟨show q.pos+q.width ≤ q.capacity by omega,(Option.some.inj ok).symm⟩
    · contradiction
  complete := by
    intro q valid
    change q.pos+q.width ≤ q.capacity at valid
    exact ⟨q.pos+q.width,by unfold advance; split <;> first | rfl | omega⟩

/-- A strict inequality rejects an exact fit. Soundness alone misses it. -/
def tooStrict (q : Request) : Option Nat :=
  if q.pos+q.width < q.capacity then some (q.pos+q.width) else none

theorem strict_is_sound (q : Request) (next : Nat) (ok : tooStrict q = some next) :
    movement.valid q ∧ movement.result q next := by
  unfold tooStrict at ok
  split at ok
  · exact ⟨show q.pos+q.width ≤ q.capacity by omega,(Option.some.inj ok).symm⟩
  · contradiction

theorem strict_fails_contract : ¬ movement.Implements tooStrict := by
  intro h
  obtain ⟨v,ok⟩ := h.complete ⟨16,9,7⟩ (by change 9+7 ≤ 16; decide)
  contradiction

/-- A different implementation needs an equivalence proof to inherit the certificate. -/
def wideAdvance (q : Request) : Option Nat :=
  if q.pos+q.width ≤ q.capacity then some (q.pos+q.width) else none

theorem wide_certified : movement.Implements wideAdvance := by
  apply advance_certified.transfer
  intro q
  unfold wideAdvance advance
  split <;> split <;> first | rfl | omega
end XuastcExamples
