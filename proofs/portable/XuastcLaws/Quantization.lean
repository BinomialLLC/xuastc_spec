import Init

/-! # Finite quantizers and rank-domain DPCM

ASTC-LDR-Decode-Notes §2 and XUASTC-LDR-Specification §Weight Decoding.
The interface needs no assumptions about sorting algorithms. Establish that
a rank enumerator covers each value and has no repeated entries, then show
that inverse lookup returns a witness. -/
set_option autoImplicit false
namespace XuastcLaws

/-- A rank table and a search operation. Only one orientation of the
inverse law must be proved by the implementer. -/
structure RankSpec where
  levels : Nat
  positive : 0 < levels
  unrank : Nat → Nat
  rank : Nat → Nat
  fits : ∀ i, i < levels → unrank i < levels
  unique : ∀ i j, i < levels → j < levels → unrank i = unrank j → i = j
  found : ∀ q, q < levels → rank q < levels ∧ unrank (rank q) = q

namespace RankSpec
variable (R : RankSpec)

theorem left_inverse (i : Nat) (hi : i < R.levels) : R.rank (R.unrank i) = i := by
  obtain ⟨h,e⟩ := R.found _ (R.fits i hi)
  exact R.unique _ _ h hi e

def residual (p q : Nat) := (R.rank q+R.levels-R.rank p)%R.levels
def restore (p d : Nat) := R.unrank ((R.rank p+d)%R.levels)

theorem restore_bound (p d : Nat) : R.restore p d < R.levels :=
  R.fits _ (Nat.mod_lt _ R.positive)

theorem dpcm_inverse (p q : Nat) (hp : p < R.levels) (hq : q < R.levels) :
    R.restore p (R.residual p q) = q := by
  have a := (R.found p hp).1
  obtain ⟨b,c⟩ := R.found q hq
  unfold restore residual
  rw [Nat.add_mod_mod,Nat.add_sub_of_le (by omega : R.rank p ≤ R.rank q+R.levels),
      Nat.add_mod_right,Nat.mod_eq_of_lt b,c]

theorem periodic (p d k : Nat) :
    R.restore p (d+R.levels*k) = R.restore p d := by
  unfold restore
  rw [← Nat.add_assoc,Nat.add_mul_mod_self_left]

/-- Branchless wraparound form of modular DPCM addition for `i, d < m`. -/
theorem ringDelta (i d m : Nat) (hi : i < m) (hd : d < m) :
    (i+d)%m = if i+d < m then i+d else i+d-m := by
  split
  · exact Nat.mod_eq_of_lt (by omega)
  · rw [Nat.mod_eq_sub_mod (by omega), Nat.mod_eq_of_lt (by omega)]

/-- Two admissible residuals may not reconstruct the same symbol. -/
theorem residual_unique (p a b : Nat) (hp : p < R.levels)
    (ha : a < R.levels) (hb : b < R.levels) (eq : R.restore p a = R.restore p b) : a = b := by
  have h := R.unique _ _ (Nat.mod_lt _ R.positive) (Nat.mod_lt _ R.positive) eq
  have rp := (R.found p hp).1
  rw [ringDelta _ a _ rp ha, ringDelta _ b _ rp hb] at h
  split at h <;> split at h <;> omega
end RankSpec

namespace RankSpec
/-- Kernel-checkable Boolean audit of a two-sided rank/unrank bijection on `0 .. n - 1`. -/
def checkPair (n : Nat) (encode decode : Nat → Nat) (i : Nat) : Bool :=
  decide (decode i < n ∧ encode i < n ∧ decode (encode i) = i ∧ encode (decode i) = i)

/-- Build a `RankSpec` directly from a kernel-checked `checkPair` certificate
    (verified with `decide`, requiring no `native_decide` or compiler trust). -/
def rankOfCheck (n : Nat) (encode decode : Nat → Nat) (hn : 0 < n)
    (cert : (List.range n).all (checkPair n encode decode) = true) : RankSpec where
  levels := n
  positive := hn
  unrank := decode
  rank := encode
  fits := by
    intro i hi
    exact (of_decide_eq_true (List.all_eq_true.mp cert i (List.mem_range.mpr hi))).1
  unique := by
    intro i j hi hj eq
    have hi' := of_decide_eq_true (List.all_eq_true.mp cert i (List.mem_range.mpr hi))
    have hj' := of_decide_eq_true (List.all_eq_true.mp cert j (List.mem_range.mpr hj))
    exact hi'.2.2.2.symm.trans ((congrArg encode eq).trans hj'.2.2.2)
  found := by
    intro q hq
    have hq' := of_decide_eq_true (List.all_eq_true.mp cert q (List.mem_range.mpr hq))
    exact ⟨hq'.2.1, hq'.2.2.1⟩
end RankSpec

/-- Nearest-ISE lookup with the specified lowest-index tie break. -/
def distance (x y : Nat) := x-y+(y-x)
structure NearestSpec where
  levels : Nat
  expand : Nat → Nat
  quant : Nat → Nat
  fit : ∀ x, quant x < levels
  best : ∀ x j, j < levels → distance (expand (quant x)) x ≤ distance (expand j) x
  first : ∀ x j, j < levels → distance (expand (quant x)) x = distance (expand j) x → quant x ≤ j

theorem NearestSpec.exact (Q : NearestSpec) (j : Nat) (hj : j < Q.levels) :
    Q.expand (Q.quant (Q.expand j)) = Q.expand j ∧ Q.quant (Q.expand j) ≤ j := by
  have h := Q.best (Q.expand j) j hj
  unfold distance at h
  exact ⟨by omega,Q.first _ j hj (by unfold distance; omega)⟩

theorem NearestSpec.deterministic (Q : NearestSpec) (x j : Nat) (hj : j < Q.levels)
    (best : ∀ i, i < Q.levels → distance (Q.expand j) x ≤ distance (Q.expand i) x)
    (first : ∀ i, i < Q.levels → distance (Q.expand j) x = distance (Q.expand i) x → j ≤ i) :
    Q.quant x = j := by
  have e := Nat.le_antisymm (Q.best x j hj) (best _ (Q.fit x))
  exact Nat.le_antisymm (Q.first _ _ hj e) (first _ (Q.fit x) e.symm)

namespace NearestSpec
/-- Kernel-checkable Boolean audit of nearest-ISE lookup with lowest-index tie break at input `x`. -/
def checkEntry (levels : Nat) (expand quant : Nat → Nat) (x : Nat) : Bool :=
  decide (quant x < levels) && (List.range levels).all fun j =>
    decide (distance (expand (quant x)) x ≤ distance (expand j) x ∧
      (distance (expand (quant x)) x = distance (expand j) x → quant x ≤ j))

/-- Certify a finite `[0, bound)` nearest-ISE lookup table (e.g. `[0, 65)` weights or `[0, 256)`
endpoints) directly via `decide`, establishing bounds, optimality, and lowest-index tie-breaking. -/
theorem nearestOfCheck (levels bound : Nat) (expand quant : Nat → Nat)
    (cert : (List.range bound).all (checkEntry levels expand quant) = true) :
    ∀ x, x < bound →
      quant x < levels ∧
      (∀ j, j < levels → distance (expand (quant x)) x ≤ distance (expand j) x) ∧
      (∀ j, j < levels → distance (expand (quant x)) x = distance (expand j) x → quant x ≤ j) := by
  intro x hx
  have h := Bool.and_eq_true_iff.mp (List.all_eq_true.mp cert x (List.mem_range.mpr hx))
  refine ⟨of_decide_eq_true h.1, ?_, ?_⟩
  · intro j hj
    exact (of_decide_eq_true (List.all_eq_true.mp h.2 j (List.mem_range.mpr hj))).1
  · intro j hj heq
    exact (of_decide_eq_true (List.all_eq_true.mp h.2 j (List.mem_range.mpr hj))).2 heq
end NearestSpec
end XuastcLaws
