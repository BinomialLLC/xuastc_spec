import Init

/-! # Stripe-local raster execution

Specification §RUN and §Block Decoding. One command emits one or more
blocks. The model abstracts over byte buffers, streaming writers and
logical block collections. Coordinates are relative to the stripe. -/
set_option autoImplicit false
namespace XuastcLaws

structure RasterSpec (σ : Type) where
  columns : Nat
  rows : Nat
  positive : 0 < columns
  bytes : σ → Nat
  emit : σ → Nat → Nat → σ → Prop
  room : ∀ {s i n t}, emit s i n t → 0 < n ∧ n ≤ columns-i%columns
  written : ∀ {s i n t}, emit s i n t → bytes t = bytes s + 16*n

/-- Universal stripe-local RUN predecessor locator (independent of Full Zstd's 64-block cap,
covering both Full Zstd and Arithmetic/Hybrid gamma-coded RUN lengths). -/
theorem sourceAny (columns i : Nat) (hc : 0 < columns) (hi : 0 < i) :
    let j := if i%columns = 0 then i-columns else i-1
    j < i ∧ (i%columns = 0 → j+columns = i) ∧ (i%columns ≠ 0 → j+1 = i) := by
  dsimp only
  split
  · rename_i hz
    have : columns ≤ i := by
      apply Nat.le_of_not_lt; intro h
      rw [Nat.mod_eq_of_lt (by omega : i < columns)] at hz
      omega
    omega
  · omega

/-- Full-Zstd RUN obligations beyond generic emission accounting (6-bit length `1..64`).
Index zero is the first block of this stripe. For Arithmetic/Hybrid gamma-coded RUNs
(which may exceed 64 up to remaining row width), use `sourceAny` and `gamma_limit`. -/
structure RunSpec (columns i n : Nat) : Prop where
  columns_pos : 0 < columns
  prior : 0 < i
  length : 1 ≤ n ∧ n ≤ 64
  room : n ≤ columns - i%columns

theorem RunSpec.source {columns i n : Nat} (r : RunSpec columns i n) :
    let j := if i%columns = 0 then i-columns else i-1
    j < i ∧ (i%columns = 0 → j+columns = i) ∧ (i%columns ≠ 0 → j+1 = i) :=
  sourceAny columns i r.columns_pos r.prior

/-- Witness that Arithmetic/Hybrid gamma RUNs (bounded by remaining row width) can exceed
Full Zstd's 6-bit 64-block `RunSpec` cap. -/
theorem run65 : 65 ≤ 66 - 1%66 ∧ ¬ RunSpec 66 1 65 := by
  refine ⟨by decide, fun h => ?_⟩
  have := h.length
  omega

/-- Profile-independent row-fit equivalence for stripe-local RUN lengths. -/
theorem run_room (cols i n : Nat) (hw : 0 < cols) (hn : 0 < n) :
    n ≤ cols - i % cols ↔ (i + n - 1) / cols = i / cols := by
  have r := Nat.mod_lt i hw
  have h := Nat.mod_add_div i cols
  rw [Nat.mul_comm] at h
  constructor
  · intro room
    apply Nat.div_eq_of_lt_le
    · omega
    · rw [Nat.add_mul, Nat.one_mul]
      omega
  · intro eq
    have rem := Nat.mod_lt (i + n - 1) hw
    have bound := Nat.mod_add_div (i + n - 1) cols
    rw [eq, Nat.mul_comm] at bound
    omega

namespace RasterSpec
variable {σ : Type} (R : RasterSpec σ)

/-- A complete suffix from position i. The stop rule requires exact coverage. -/
inductive Suffix : σ → Nat → List Nat → σ → Prop
  | finish (s) : Suffix s (R.columns * R.rows) [] s
  | next {s i n t ns u} : R.emit s i n t → Suffix t (i+n) ns u → Suffix s i (n::ns) u

theorem within_row {s t : σ} {i n : Nat} (h : R.emit s i n t) (k : Nat) (hk : k < n) :
    (i+k)/R.columns = i/R.columns ∧ (i+k)%R.columns = i%R.columns+k := by
  have := (R.room h).2
  have hm : i%R.columns+k < R.columns := by omega
  have eq : i+k = i%R.columns+k+R.columns*(i/R.columns) := by
    have := Nat.mod_add_div i R.columns
    omega
  rw [eq,Nat.add_mul_div_left _ _ R.positive,Nat.div_eq_of_lt hm,Nat.zero_add,
      Nat.add_mul_mod_self_left,Nat.mod_eq_of_lt hm]
  exact ⟨rfl,rfl⟩

theorem suffix_count {s t : σ} {i : Nat} {ns : List Nat} (trace : R.Suffix s i ns t) :
    i+ns.sum = R.columns*R.rows ∧ R.bytes t = R.bytes s + 16*ns.sum ∧ ns.length ≤ ns.sum := by
  induction trace with
  | finish => simp
  | next h _ ih =>
    have := R.written h
    have := (R.room h).1
    rw [List.sum_cons,List.length_cons]
    omega

/-- Exact block and byte totals, with an upper bound on command count. -/
theorem complete {s t : σ} {ns : List Nat} (trace : R.Suffix s 0 ns t) :
    ns.sum = R.columns*R.rows ∧ R.bytes t = R.bytes s + 16*(R.columns*R.rows) ∧
    ns.length ≤ R.columns*R.rows := by
  obtain ⟨a,b,c⟩ := R.suffix_count trace
  omega

theorem progress {s t : σ} {i n : Nat} (h : R.emit s i n t)
    (more : i < R.columns*R.rows) :
    R.columns*R.rows-(i+n) < R.columns*R.rows-i := by
  have := (R.room h).1
  omega
end RasterSpec

/-- Each gamma tail step appends one binary digit. -/
inductive GammaTail : Nat → Nat → Prop
  | start : GammaTail 0 1
  | bit {k v b} : GammaTail k v → b < 2 → GammaTail (k+1) (2*v+b)

theorem gamma_bounds {k v : Nat} (h : GammaTail k v) : 2^k ≤ v ∧ v < 2^(k+1) := by
  induction h with
  | start => decide
  | bit _ hb ih => rw [Nat.pow_succ 2 (_+1)]; rw [Nat.pow_succ] at *; omega

theorem gamma_limit {k v : Nat} (h : GammaTail k v) (limit : k ≤ 16) :
    0 < v ∧ v ≤ 131071 := by
  have := gamma_bounds h
  have := Nat.pow_pos (by decide : 0 < 2) (n := k)
  have := Nat.pow_le_pow_right (by decide : 0 < 2) (by omega : k+1 ≤ 17)
  omega
end XuastcLaws
