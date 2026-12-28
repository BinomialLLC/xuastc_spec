import Init

/-! # How to bind a specification to a real implementation

The contract is indexed by the exact program under review. It separates
the allowed input domain, a reference relation, and the acceptance rule.
A proof that only describes success does not imply acceptance. -/
set_option autoImplicit false
namespace XuastcLaws

structure Contract (I O : Type) where
  valid : I → Prop
  result : I → O → Prop

namespace Contract
variable {I O : Type} (S : Contract I O)

/-- Use Option to forget diagnostic detail. A failing program returns none. -/
structure Implements (run : I → Option O) : Prop where
  sound : ∀ x y, run x = some y → S.valid x ∧ S.result x y
  complete : ∀ x, S.valid x → ∃ y, run x = some y

variable {S : Contract I O} {f g : I → Option O}

theorem Implements.accepts_iff (h : S.Implements f) (x : I) :
    (∃ y, f x = some y) ↔ S.valid x := by
  exact ⟨fun ⟨y,ok⟩ => (h.sound x y ok).1,h.complete x⟩

theorem Implements.rejects_iff (h : S.Implements f) (x : I) :
    f x = none ↔ ¬ S.valid x := by
  rw [← h.accepts_iff]
  cases f x <;> simp

theorem Implements.agree (a : S.Implements f) (b : S.Implements g)
    (det : ∀ x y z, S.valid x → S.result x y → S.result x z → y = z) :
    ∀ x, f x = g x := by
  intro x
  cases e : f x with
  | none => exact ((b.rejects_iff x).mpr ((a.rejects_iff x).mp e)).symm
  | some y =>
    obtain ⟨hx,hy⟩ := a.sound x y e
    obtain ⟨z,hz⟩ := b.complete x hx
    rw [hz,det x y z hx hy (b.sound x z hz).2]

/-- Transfer an existing certificate across a separately proved refinement.
A finite collection of test comparisons does not have this type. -/
theorem Implements.transfer (h : S.Implements f) (eq : ∀ i, g i = f i) :
    S.Implements g := by
  rw [funext eq]
  exact h

/-- Compose two certified stages. A valid input to the first stage must
produce an admissible input to the second stage. -/
def pipeline {M : Type} (A : Contract I M) (B : Contract M O) : Contract I O where
  valid := A.valid
  result x z := ∃ y, A.result x y ∧ B.result y z

theorem compose {M : Type} {A : Contract I M} {B : Contract M O}
    {first : I → Option M} {second : M → Option O}
    (a : A.Implements first) (b : B.Implements second)
    (link : ∀ x y, A.valid x → A.result x y → B.valid y) :
    (pipeline A B).Implements (fun x => (first x).bind second) where
  sound := by
    intro x z ok
    cases e : first x with
    | none => simp [e] at ok
    | some y =>
      obtain ⟨hx,hy⟩ := a.sound x y e
      have h : second y = some z := by simpa [e] using ok
      exact ⟨hx,y,hy,(b.sound y z h).2⟩
  complete := by
    intro x hx
    obtain ⟨y,hy⟩ := a.complete x hx
    obtain ⟨z,hz⟩ := b.complete y (link x y hx (a.sound x y hy).2)
    exact ⟨z,by simp [hy,hz]⟩
end Contract
end XuastcLaws
