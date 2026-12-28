import Init

/-! # KTX2 slices, striped payloads and the prediction window

See Container and KTX2, Normative Container and Validation Limits, and
Stripes, Offset Table and Stripe Edge Rule. Offsets are natural numbers,
so each proof precedes any narrowing to a machine index. -/
set_option autoImplicit false
namespace XuastcLaws

/-- A bounded subrange of a parent, including the empty span at its end. -/
structure Span (capacity : Nat) where
  start : Nat
  size : Nat
  fits : start + size ≤ capacity

namespace Span
variable {cap : Nat} (outer : Span cap)
def sub (inner : Span outer.size) : Span cap :=
  ⟨outer.start + inner.start,inner.size,by
    have := outer.fits
    have := inner.fits
    omega⟩

theorem index (inner : Span outer.size) (i : Nat) (h : i < inner.size) :
    outer.start + inner.start + i < cap := by
  have := outer.fits
  have := inner.fits
  omega

theorem sub_disjoint (x y : Span outer.size) (h : x.start+x.size ≤ y.start) :
    (outer.sub x).start + (outer.sub x).size ≤ (outer.sub y).start := by
  simp only [sub]
  omega

theorem entry_bounds (base count stride endPos j : Nat)
    (table : base+count*stride ≤ endPos) (idx : j < count) :
    base+j*stride+stride ≤ endPos := by
  have h := Nat.mul_le_mul_right stride idx
  rw [Nat.succ_mul] at h
  omega
end Span

/-- A syntax 4 offset table or the prefix sums of syntax 5 counts. -/
structure StripeLayoutSpec where
  stripes : Nat
  bytes : Nat
  start : Nat → Nat
  first : start 0 = 0
  last : start stripes = bytes
  ordered : ∀ i j, i ≤ j → j ≤ stripes → start i ≤ start j

namespace StripeLayoutSpec
variable (S : StripeLayoutSpec)
def span (i : Nat) (hi : i < S.stripes) : Span S.bytes :=
  ⟨S.start i,S.start (i+1)-S.start i,by
    have := S.ordered i (i+1) (by omega) hi
    have := S.ordered (i+1) S.stripes hi (by omega)
    have := S.last
    omega⟩

theorem exact_end (i : Nat) (hi : i < S.stripes) :
    (S.span i hi).start + (S.span i hi).size = S.start (i+1) := by
  have := S.ordered i (i+1) (by omega) hi
  simp only [span]
  omega

theorem disjoint (i j : Nat) (ij : i < j) (hj : j < S.stripes) :
    (S.span i (by omega)).start + (S.span i (by omega)).size ≤ (S.span j hj).start := by
  rw [S.exact_end]
  exact S.ordered _ _ ij (by omega)

/-- Existence of an owner for every byte. Repeated offsets (empty spans) are legal. -/
theorem covers (p : Nat) (hp : p < S.bytes) :
    ∃ i, i < S.stripes ∧ S.start i ≤ p ∧ p < S.start (i+1) := by
  have aux : ∀ n, n ≤ S.stripes → p < S.start n →
      ∃ i, i < n ∧ S.start i ≤ p ∧ p < S.start (i+1) := by
    intro n
    induction n with
    | zero => simp [S.first]
    | succ n ih =>
      intro hn h
      by_cases lt : p < S.start n
      · obtain ⟨i,hi,a,b⟩ := ih (by omega) lt
        exact ⟨i,by omega,a,b⟩
      · exact ⟨n,by omega,by omega,h⟩
  exact aux S.stripes (by omega) (by rwa [S.last])
/-- A byte has exactly one owner, even with repeated offsets. -/
theorem covers_unique (p : Nat) (hp : p < S.bytes) :
    ∃ i, (i < S.stripes ∧ S.start i ≤ p ∧ p < S.start (i+1)) ∧
      ∀ j, j < S.stripes → S.start j ≤ p → p < S.start (j+1) → j = i := by
  obtain ⟨i,hi,a,b⟩ := S.covers p hp
  refine ⟨i,⟨hi,a,b⟩,?_⟩
  intro j hj c d
  have sep : ∀ x y, x < y → y < S.stripes → S.start (x+1) ≤ S.start y := by
    intro x y h k
    have e := S.disjoint x y h k
    rw [S.exact_end] at e
    exact e
  rcases Nat.lt_trichotomy j i with h | h | h
  · have := sep j i h hi
    omega
  · exact h
  · have := sep i j h hj
    omega
end StripeLayoutSpec

namespace StripeLayoutSpec
/-- Prefix sums of a list of per-stripe byte counts (Syntax 5 offset table). -/
def prefixFrom (counts : List Nat) : Nat → Nat
  | 0 => 0
  | i + 1 => prefixFrom counts i + counts.getD i 0

theorem prefixFrom_first (counts : List Nat) : prefixFrom counts 0 = 0 := rfl

theorem prefixFrom_cons (c : Nat) (cs : List Nat) :
    ∀ i, 1 ≤ i → prefixFrom (c :: cs) i = c + prefixFrom cs (i - 1) := by
  intro i hi
  induction i with
  | zero => omega
  | succ k ih =>
    cases k with
    | zero => simp [prefixFrom]
    | succ k' =>
      have h1 : prefixFrom (c :: cs) (k' + 1) = c + prefixFrom cs k' := ih (by omega)
      change prefixFrom (c :: cs) (k' + 1) + (c :: cs).getD (k' + 1) 0 =
        c + prefixFrom cs (k' + 1 + 1 - 1)
      rw [show k' + 1 + 1 - 1 = k' + 1 by omega, h1]
      have hget : (c :: cs).getD (k' + 1) 0 = cs.getD k' 0 := by simp
      rw [hget]
      rw [show prefixFrom cs (k' + 1) = prefixFrom cs k' + cs.getD k' 0 from rfl]
      omega

theorem prefixFrom_last (counts : List Nat) :
    prefixFrom counts counts.length = counts.sum := by
  induction counts with
  | nil => rfl
  | cons c cs ih =>
    have h := prefixFrom_cons c cs (cs.length + 1) (by omega)
    simp only [List.length_cons]
    rw [h]
    simp only [Nat.add_sub_cancel_right, List.sum_cons]
    rw [ih]

theorem prefixFrom_mono (counts : List Nat) :
    ∀ i j, i ≤ j → prefixFrom counts i ≤ prefixFrom counts j := by
  intro i j hij
  induction j with
  | zero =>
    have hi0 : i = 0 := by omega
    rw [hi0]
    exact Nat.le_refl _
  | succ j' ih =>
    have hstep : prefixFrom counts j' ≤ prefixFrom counts (j' + 1) := by
      simp only [prefixFrom]
      omega
    rcases Nat.eq_or_lt_of_le hij with rfl | hlt
    · exact Nat.le_refl _
    · exact Nat.le_trans (ih (by omega)) hstep

/-- Build a `StripeLayoutSpec` directly from a list of per-stripe byte counts. -/
def stripeLayoutOfCounts (counts : List Nat) : StripeLayoutSpec where
  stripes := counts.length
  bytes := counts.sum
  start := prefixFrom counts
  first := prefixFrom_first counts
  last := prefixFrom_last counts
  ordered := fun i j hij _ => prefixFrom_mono counts i j hij
end StripeLayoutSpec

/-- The sum check applies to the declared content sizes before decompression. -/
theorem budget_member (sizes : List Nat) (n cap : Nat) (mem : n ∈ sizes)
    (h : sizes.sum ≤ cap) : n ≤ cap := by
  induction sizes with
  | nil => contradiction
  | cons x xs ih =>
    rw [List.sum_cons] at h
    rcases List.mem_cons.mp mem with rfl | m
    · omega
    · exact ih m (by omega)

structure BlockPredictorSpec where
  columns : Nat
  history : Nat
  colsPositive : 0 < columns
  rowsPositive : 0 < history

namespace BlockPredictorSpec
variable (B : BlockPredictorSpec)
def slot (i : Nat) := i % (B.columns*B.history)
def Live (now prior : Nat) := prior < now ∧ now < prior+B.columns*B.history

theorem distinct (now prior : Nat) (h : B.Live now prior) : B.slot now ≠ B.slot prior := by
  intro eq
  unfold slot at eq
  unfold Live at h
  let n := B.columns*B.history
  change now%n = prior%n at eq
  change prior < now ∧ now < prior+n at h
  have a := Nat.mod_add_div now n
  have b := Nat.mod_add_div prior n
  by_cases le : now/n ≤ prior/n
  · have := Nat.mul_le_mul_left n le
    omega
  · have d := Nat.mul_le_mul_left n (show prior/n+1 ≤ now/n by omega)
    rw [Nat.mul_succ] at d
    omega

/-- A row-local coordinate check suffices for the entire ring lifetime. -/
theorem live_xy (x y u v : Nat) (hx : x < B.columns) (hu : u < B.columns)
    (past : v < y ∨ (v = y ∧ u < x)) (recent : y < v+B.history) :
    B.Live (y*B.columns+x) (v*B.columns+u) := by
  unfold Live
  have hi := Nat.mul_le_mul_right B.columns recent
  rw [Nat.succ_mul,Nat.add_mul,Nat.mul_comm B.history] at hi
  rcases past with h | ⟨rfl,h⟩
  · have lo := Nat.mul_le_mul_right B.columns h
    rw [Nat.succ_mul] at lo
    omega
  · omega
end BlockPredictorSpec
end XuastcLaws
