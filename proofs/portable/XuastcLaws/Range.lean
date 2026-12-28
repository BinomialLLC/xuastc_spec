import Init

/-! # Range-Coding §§Renormalization and Decode Adaptive Symbol

Intervals are half open. The top boundary is the *unrounded* range length.
Only order properties of the cumulative table are required. -/
set_option autoImplicit false
namespace XuastcLaws

structure RangeDecoderSpec where
  length : Nat
  value : Nat
  normalized : 2^24 ≤ length
  fits : length < 2^32
  inside : value < length

namespace RangeDecoderSpec
variable (R : RangeDecoderSpec)

theorem scale_pos (k : Nat) (hk : k ≤ 20) : 0 < R.length / 2^k := by
  apply Nat.div_pos
  · exact Nat.le_trans (Nat.pow_le_pow_right (by decide : 0 < 2) (by omega : k ≤ 24)) R.normalized
  · exact Nat.pow_pos (by decide)

/-- Tighter direct-code scale lower bound: for `k ≤ 20`, `R.length / 2^k ≥ 16`. -/
theorem direct_scale_ge16 (k : Nat) (hk : k ≤ 20) : 16 ≤ R.length / 2^k := by
  have hpow : 16 * 2^k ≤ 2^24 := by
    have : 2^k ≤ 2^20 := Nat.pow_le_pow_right (by decide : 0 < 2) hk
    omega
  exact (Nat.le_div_iff_mul_le (Nat.pow_pos (by decide : 0 < 2))).mpr (Nat.le_trans hpow R.normalized)

/-- Exact equivalence between quotient acceptance and upper-bound guard for `get_bits(k)`. -/
theorem direct_accept (l v k : Nat) (hd : 0 < l/2^k) :
    v/(l/2^k) < 2^k ↔ v < 2^k*(l/2^k) := Nat.div_lt_iff_lt_mul hd

/-- Adaptive binary split (`decode_bit`) before renormalization: both halves are at least
`2048` and the residual value stays strictly inside the chosen half. -/
theorem decode_bit_step (p : Nat) (hp0 : 0 < p) (hp : p < 8192) :
    let x := p * (R.length / 8192)
    2048 ≤ x ∧ 2048 ≤ R.length - x ∧
      (if R.value ≥ x then R.value - x < R.length - x else R.value < x) := by
  dsimp only
  have hL := R.normalized
  have hv := R.inside
  have a : 1 * (R.length / 8192) ≤ p * (R.length / 8192) := Nat.mul_le_mul_right _ hp0
  have b : (p + 1) * (R.length / 8192) ≤ 8192 * (R.length / 8192) := Nat.mul_le_mul_right _ hp
  rw [Nat.add_mul, Nat.one_mul] at b
  refine ⟨by omega, by omega, ?_⟩
  split <;> omega

/-- The strict guard matters. Normalization alone does not exclude the
rounded-off part at the top of a direct-code interval. -/
theorem direct_interval (k : Nat) (hk : k ≤ 20)
    (accepted : R.value / (R.length / 2^k) < 2^k) :
    let d := R.length / 2^k
    let i := R.value / d
    i*d ≤ R.value ∧ R.value < (i+1)*d ∧ (i+1)*d ≤ R.length := by
  have lo := Nat.div_mul_le_self R.value (R.length / 2^k)
  have hi := Nat.lt_mul_div_succ R.value (R.scale_pos k hk)
  rw [Nat.mul_comm] at hi
  exact ⟨lo,hi,Nat.le_trans (Nat.mul_le_mul_right _ accepted) (Nat.mul_div_le _ _)⟩

/-- Non-adaptive get_bit before renormalization. The first component is
the bit, the second the residual value. This is distinct from get_bits(1)
and from a probability-weighted adaptive binary step. -/
def getBit (length value : Nat) : Nat × Nat :=
  if value < length/2 then (0,value) else (1,value-length/2)

/-- Exactly the guard required to retain the strict interval invariant.
For valid encoded input the caller must supply the encoder-side bound.
A decoder may also enforce the bound directly. -/
theorem get_bit_inside_iff (length value : Nat) :
    (getBit length value).2 < length/2 ↔ value < 2*(length/2) := by
  unfold getBit
  split <;> dsimp only <;> omega

theorem get_bit_preserves (guard : R.value < 2*(R.length/2)) :
    let p := getBit R.length R.value
    0 < R.length/2 ∧ p.1 < 2 ∧ p.2 < R.length/2 ∧
      R.value = p.1*(R.length/2) + p.2 := by
  dsimp only
  have := R.normalized
  unfold getBit
  split <;> simp only [Nat.zero_mul,Nat.one_mul] <;> omega

/-- Among initially in-range values only the last position of an odd
interval can violate the guard. It lands exactly at the excluded endpoint. -/
theorem get_bit_boundary (bad : 2*(R.length/2) ≤ R.value) :
    R.length % 2 = 1 ∧ R.value + 1 = R.length ∧
    getBit R.length R.value = (1,R.length/2) := by
  have := R.inside
  unfold getBit
  split
  · omega
  · exact ⟨by omega,by omega,congrArg (Prod.mk 1) (by omega)⟩

theorem shift_preserves (v l byte : Nat) (hv : v < l) (hl : l < 2^24) (hb : byte < 256) :
    v*256+byte < l*256 ∧ l*256 < 2^32 ∧ (v*256+byte)%2^32 = v*256+byte := by
  exact ⟨by omega,by omega,Nat.mod_eq_of_lt (by omega)⟩

/-- At most one byte is needed after a guarded get_bit. -/
theorem get_bit_renorm (guard : R.value < 2*(R.length/2))
    (small : R.length/2 < 2^24) (b : Nat) (hb : b < 256) :
    let v := (getBit R.length R.value).2 * 256 + b
    let l := R.length/2 * 256
    2^24 ≤ l ∧ l < 2^32 ∧ v < l ∧ v%2^32 = v := by
  obtain ⟨lt,fit,eq⟩ := shift_preserves _ _ b (R.get_bit_preserves guard).2.2.1 small hb
  have := R.normalized
  exact ⟨by omega,fit,lt,eq⟩

/-- Combined guarded `get_bit` + one-byte renormalization step: proves decoded bit bounds,
exact split identity, and post-renormalization range-decoder invariants together. -/
theorem get_bit_step_with_byte (guard : R.value < 2 * (R.length / 2))
    (small : R.length / 2 < 2 ^ 24) (b : Nat) (hb : b < 256) :
    let p := getBit R.length R.value
    let v := p.2 * 256 + b
    let l := R.length / 2 * 256
    p.1 < 2 ∧ R.value = p.1 * (R.length / 2) + p.2 ∧
      2 ^ 24 ≤ l ∧ l < 2 ^ 32 ∧ v < l := by
  have hp := R.get_bit_preserves guard
  have hr := R.get_bit_renorm guard small b hb
  dsimp only at hp hr ⊢
  exact ⟨hp.2.1, hp.2.2.2, hr.1, hr.2.1, hr.2.2.1⟩

/-- Concrete normalized state at the odd-interval boundary (`length = 2^24 + 1`, `value = 2^24`):
satisfies `RangeDecoderSpec` (`value < length`), yet violates the strict `get_bit` guard. -/
def oddBoundary : RangeDecoderSpec where
  length := 2 ^ 24 + 1
  value := 2 ^ 24
  normalized := by decide
  fits := by decide
  inside := by decide

/-- Witness that without the strict guard `value < 2 * (length / 2)`, `getBit` breaks `value' < length'`. -/
theorem get_bit_without_guard_counterexample :
    ¬ ((getBit oddBoundary.length oddBoundary.value).2 < oddBoundary.length / 2) ∧
    ¬ (oddBoundary.value < 2 * (oddBoundary.length / 2)) := by
  decide

theorem direct_remainder (v d : Nat) (hd : 0 < d) :
    v - (v/d)*d = v%d ∧ v - (v/d)*d < d := by
  have h := Nat.mod_add_div v d
  rw [Nat.mul_comm d] at h
  have := Nat.mod_lt v hd
  omega

/-- One conditional byte-renormalization step on `(value, length)`. -/
def renormStep (s : Nat × Nat) (byte : Nat) : Nat × Nat :=
  if s.2 < 2^24 then (s.1 * 256 + byte, s.2 * 256) else s

/-- Three conditional byte-renormalization steps always restore `2^24 ≤ length < 2^32`
and preserve `value < length` for any positive `length < 2^32`. -/
theorem renorm3 (v l : Nat) (b : Nat → Nat)
    (hl0 : 0 < l) (hl32 : l < 2^32) (hv : v < l) (hb : ∀ i, b i < 256) :
    let s := renormStep (renormStep (renormStep (v, l) (b 0)) (b 1)) (b 2)
    2^24 ≤ s.2 ∧ s.2 < 2^32 ∧ s.1 < s.2 := by
  have hb0 := hb 0
  have hb1 := hb 1
  have hb2 := hb 2
  dsimp only [renormStep]
  repeat
    first | omega | split

/-- Combined `get_bits(k)` transition: under the acceptance guard `v / (l / 2^k) < 2^k`,
the decoded quotient is in `[0, 2^k)` and 3-byte renormalization restores the full
`RangeDecoderSpec` invariant (`2^24 ≤ length < 2^32` and `value < length`). -/
theorem get_bits_step (k : Nat) (hk : k ≤ 20) (b : Nat → Nat) (hb : ∀ i, b i < 256)
    (accepted : R.value / (R.length / 2^k) < 2^k) :
    let d := R.length / 2^k
    let q := R.value / d
    let s := renormStep (renormStep (renormStep (R.value - q * d, d) (b 0)) (b 1)) (b 2)
    q < 2^k ∧ 2^24 ≤ s.2 ∧ s.2 < 2^32 ∧ s.1 < s.2 := by
  dsimp only
  have hd0 : 0 < R.length / 2^k := R.scale_pos k hk
  have hd32 : R.length / 2^k < 2^32 := Nat.lt_of_le_of_lt (Nat.div_le_self _ _) R.fits
  have hrem := (direct_remainder R.value (R.length / 2^k) hd0).2
  exact ⟨accepted, renorm3 _ _ b hd0 hd32 hrem hb⟩

/-- Combined adaptive binary (`decode_bit`) transition: for `0 < p < 8192`, 3-byte
renormalization restores the full `RangeDecoderSpec` invariant on both branches. -/
theorem decode_bit_renorm (p : Nat) (hp0 : 0 < p) (hp : p < 8192)
    (b : Nat → Nat) (hb : ∀ i, b i < 256) :
    let x := p * (R.length / 8192)
    let state := if R.value ≥ x then (R.value - x, R.length - x) else (R.value, x)
    let s := renormStep (renormStep (renormStep state (b 0)) (b 1)) (b 2)
    2^24 ≤ s.2 ∧ s.2 < 2^32 ∧ s.1 < s.2 := by
  dsimp only
  obtain ⟨hx, hrx, hlt⟩ := R.decode_bit_step p hp0 hp
  have hfits := R.fits
  split
  · split at hlt
    · exact renorm3 _ _ b (by omega) (by omega) hlt hb
    · omega
  · split at hlt
    · omega
    · exact renorm3 _ _ b (by omega) (by omega) hlt hb
end RangeDecoderSpec

/-- A decoder may use a table, linear scan, or binary search. Its candidate
interval must bracket the value and shrink to an adjacent pair. -/
structure SymbolTable where
  count : Nat
  boundary : Nat → Nat
  first : boundary 0 = 0
  increasing : ∀ i j, i < j → j ≤ count → boundary i < boundary j

namespace SymbolTable
variable (T : SymbolTable)

/-- Reference binary search by finite bisection. -/
def search (v : Nat) : Nat → Nat → Nat → Nat
  | 0, lo, _ => lo
  | fuel+1, lo, hi =>
    if hi ≤ lo+1 then lo
    else if T.boundary ((lo+hi)/2) ≤ v then search v fuel ((lo+hi)/2) hi
    else search v fuel lo ((lo+hi)/2)

def Selects (v i : Nat) := i < T.count ∧ T.boundary i ≤ v ∧ v < T.boundary (i+1)

theorem bracket (v k lo hi : Nat) (width : hi-lo ≤ 2^k)
    (lt : lo < hi) (endOk : hi ≤ T.count)
    (lower : T.boundary lo ≤ v) (upper : v < T.boundary hi) :
    T.Selects v (T.search v k lo hi) := by
  induction k generalizing lo hi with
  | zero =>
    rw [search]
    have eq : lo+1 = hi := by omega
    exact ⟨by omega,lower,eq.symm ▸ upper⟩
  | succ k ih =>
    rw [Nat.pow_succ] at width
    rw [search]
    split
    · have eq : lo+1 = hi := by omega
      exact ⟨by omega,lower,eq.symm ▸ upper⟩
    · split
      · exact ih _ _ (by omega) (by omega) endOk (by assumption) upper
      · exact ih _ _ (by omega) (by omega) (by omega) lower (by omega)

theorem select_symbol (v : Nat) (size : 0 < T.count) (limit : T.count ≤ 2048)
    (valid : v < T.boundary T.count) :
    T.Selects v (T.search v 12 0 T.count) :=
  T.bracket v 12 0 T.count (by omega) size (by omega) (by rw [T.first]; omega) valid

/-- Proof-free binary bisection taking only the boundary lookup function. -/
def bisect (edge : Nat → Nat) (v : Nat) : Nat → Nat → Nat → Nat
  | 0, lo, _ => lo
  | k+1, lo, hi =>
    if hi ≤ lo+1 then lo
    else if edge ((lo+hi)/2) ≤ v then bisect edge v k ((lo+hi)/2) hi
    else bisect edge v k lo ((lo+hi)/2)

theorem bisect_eq (v fuel lo hi : Nat) :
    bisect T.boundary v fuel lo hi = T.search v fuel lo hi := by
  induction fuel generalizing lo hi with
  | zero => rfl
  | succ k ih => simp only [bisect, SymbolTable.search, ih]

/-- Tight 11-step bisection (`2^11 = 2048`) on proof-free `bisect`. -/
theorem select11 (v : Nat) (size : 0 < T.count) (limit : T.count ≤ 2048)
    (valid : v < T.boundary T.count) :
    T.Selects v (bisect T.boundary v 11 0 T.count) := by
  rw [T.bisect_eq]
  exact T.bracket v 11 0 T.count (by omega) size (by omega) (by rw [T.first]; omega) valid

theorem unique (v i j : Nat) (a : T.Selects v i) (b : T.Selects v j) : i = j := by
  unfold Selects at a b
  have h : ∀ x y, x ≤ y → y ≤ T.count → T.boundary x ≤ T.boundary y := by
    intro x y hxy hy
    rcases Nat.eq_or_lt_of_le hxy with rfl | h
    · exact Nat.le_refl _
    · exact Nat.le_of_lt (T.increasing _ _ h hy)
  rcases Nat.lt_trichotomy i j with l | e | g
  · have := h (i+1) j l (by omega)
    omega
  · exact e
  · have := h (j+1) i g (by omega)
    omega

/-- Scale an integer cumulative table, retaining the entire rounding remainder
in the last symbol, as required by the arithmetic profile. -/
def scaled (R : RangeDecoderSpec) (norm : T.boundary T.count = 32768)
    (size : 0 < T.count) : SymbolTable where
  count := T.count
  boundary i := if i = T.count then R.length else (R.length / 32768)*T.boundary i
  first := by simp [Nat.ne_of_lt size,T.first]
  increasing := by
    intro i j h hj
    have hi : i ≠ T.count := by omega
    have hs : 0 < R.length/32768 := R.scale_pos 15 (by decide)
    have step := Nat.mul_lt_mul_of_pos_left (T.increasing i j h hj) hs
    simp [hi]
    split
    · subst j
      rw [norm] at step
      exact Nat.lt_of_lt_of_le step (Nat.div_mul_le_self _ _)
    · exact step

theorem scaled_search (R : RangeDecoderSpec) (norm : T.boundary T.count = 32768)
    (size : 0 < T.count) (lim : T.count ≤ 2048) :
    let U := T.scaled R norm size
    U.Selects R.value (U.search R.value 12 0 T.count) := by
  apply (T.scaled R norm size).select_symbol R.value size lim
  simpa [scaled] using R.inside

/-- Tight 11-step proof-free bisection on a scaled symbol table. -/
theorem scaled_bisect (R : RangeDecoderSpec) (norm : T.boundary T.count = 32768)
    (size : 0 < T.count) (lim : T.count ≤ 2048) :
    let U := T.scaled R norm size
    U.Selects R.value (SymbolTable.bisect U.boundary R.value 11 0 T.count) :=
  (T.scaled R norm size).select11 R.value size lim (by simpa [scaled] using R.inside)

/-- Combined multi-symbol (`decode_sym`) transition: 11-step bisection selects the unique
bracketed symbol `i` and 3-byte renormalization restores the full `RangeDecoderSpec` invariant. -/
theorem scaled_step_renorm (R : RangeDecoderSpec) (norm : T.boundary T.count = 32768)
    (size : 0 < T.count) (lim : T.count ≤ 2048)
    (b : Nat → Nat) (hb : ∀ j, b j < 256) :
    let U := T.scaled R norm size
    let i := SymbolTable.bisect U.boundary R.value 11 0 T.count
    let lo := U.boundary i
    let hi := U.boundary (i + 1)
    let s := RangeDecoderSpec.renormStep
      (RangeDecoderSpec.renormStep
        (RangeDecoderSpec.renormStep (R.value - lo, hi - lo) (b 0)) (b 1)) (b 2)
    U.Selects R.value i ∧ 2^24 ≤ s.2 ∧ s.2 < 2^32 ∧ s.1 < s.2 := by
  dsimp only
  have hsel := T.scaled_bisect R norm size lim
  dsimp only at hsel
  have hbound : (T.scaled R norm size).boundary
      (SymbolTable.bisect (T.scaled R norm size).boundary R.value 11 0 T.count + 1) ≤ R.length := by
    have hi : SymbolTable.bisect (T.scaled R norm size).boundary R.value 11 0 T.count + 1 ≤
        (T.scaled R norm size).count := hsel.1
    rcases Nat.eq_or_lt_of_le hi with heq | hlt
    · rw [heq]; simp [scaled]
    · have hlt' := (T.scaled R norm size).increasing _ _ hlt (Nat.le_refl _)
      have hlast : (T.scaled R norm size).boundary (T.scaled R norm size).count = R.length := by
        simp [scaled]
      omega
  have hfits := R.fits
  obtain ⟨hi_lt, hlo, hhi⟩ := hsel
  exact ⟨⟨hi_lt, hlo, hhi⟩, RangeDecoderSpec.renorm3 _ _ b (by omega) (by omega) (by omega) hb⟩
end SymbolTable

/-- Division monotonicity helper: adding at least `D > 0` increases the quotient by at least `1`. -/
theorem nat_div_add_ge (A B D : Nat) (hD : 0 < D) (hB : D ≤ B) :
    A / D + 1 ≤ (A + B) / D := by
  have h1 : (A + D * 1) / D = A / D + 1 := Nat.add_mul_div_left A 1 hD
  have h2 : (A + D * 1) / D ≤ (A + B) / D := Nat.div_le_div_right (by omega)
  omega

namespace SymbolTable
/-- Multi-symbol cumulative scaling (`DM_LEN_SHIFT = 15`, shift `31 - 15 = 16`): any positive
frequency increment `f ≥ 1` strictly increases the scaled cumulative boundary when `total < 32768`. -/
theorem scaled_step_gap (total s f : Nat) (htot : 0 < total) (htot32 : total < 32768)
    (hf : 1 ≤ f) :
    ((2 ^ 31 / total * s) >>> 16) < ((2 ^ 31 / total * (s + f)) >>> 16) := by
  rw [Nat.shiftRight_eq_div_pow, Nat.shiftRight_eq_div_pow]
  have h16 : 2 ^ 16 = 65536 := by decide
  rw [h16]
  have hscale : 65536 ≤ 2 ^ 31 / total := by
    have hle : 2 ^ 31 / 32768 ≤ 2 ^ 31 / total :=
      Nat.div_le_div_left (by omega) (by omega)
    have he : 2 ^ 31 / 32768 = 65536 := by decide
    omega
  have hB : 65536 ≤ 2 ^ 31 / total * f := by
    have h1 := Nat.mul_le_mul_right f hscale
    have h2 : 65536 * 1 ≤ 65536 * f := Nat.mul_le_mul_left 65536 hf
    omega
  have hgap := nat_div_add_ge (2 ^ 31 / total * s) (2 ^ 31 / total * f) 65536 (by decide) hB
  rw [← Nat.mul_add] at hgap
  omega

/-- Every interior scaled cumulative boundary stays strictly below `DM_MAX_COUNT = 32768`. -/
theorem scaled_cum_lt_max (total s : Nat) (htot : 0 < total) (htot32 : total < 32768)
    (hs : s < total) :
    ((2 ^ 31 / total * s) >>> 16) < 32768 := by
  rw [Nat.shiftRight_eq_div_pow]
  have hscale : 0 < 2 ^ 31 / total := by
    have hle : 2 ^ 31 / 32768 ≤ 2 ^ 31 / total :=
      Nat.div_le_div_left (by omega) (by omega)
    have he : 2 ^ 31 / 32768 = 65536 := by decide
    omega
  have hlt : 2 ^ 31 / total * s < 2 ^ 31 / total * total :=
    Nat.mul_lt_mul_of_pos_left hs hscale
  have hle : 2 ^ 31 / total * total ≤ 2 ^ 31 := Nat.div_mul_le_self (2 ^ 31) total
  have h16 : 2 ^ 16 = 65536 := by decide
  have h31 : 2 ^ 31 = 32768 * 65536 := by decide
  rw [h16]
  omega

/-- Strictly increasing scaled cumulative table for `update_multi_model` (`>>> 16`). -/
theorem scaled_cum_strict (total n : Nat) (P : Nat → Nat)
    (htot : 0 < total) (htot32 : total < 32768)
    (hstep : ∀ k, k < n → P k + 1 ≤ P (k + 1)) :
    ∀ i j, i < j → j ≤ n →
      ((2 ^ 31 / total * P i) >>> 16) < ((2 ^ 31 / total * P j) >>> 16) := by
  intro i j hij hj
  let f : Nat → Nat := fun k => (2 ^ 31 / total * P k) >>> 16
  have step : ∀ k, k < n → f k < f (k + 1) := by
    intro k hk
    have hf : 1 ≤ P (k + 1) - P k := by have := hstep k hk; omega
    have hEq : P k + (P (k + 1) - P k) = P (k + 1) := by have := hstep k hk; omega
    have h := scaled_step_gap total (P k) (P (k + 1) - P k) htot htot32 hf
    dsimp only [f]
    rwa [hEq] at h
  have chain : ∀ d i, i + d ≤ n → 1 ≤ d → f i < f (i + d) := by
    intro d
    induction d with
    | zero => intro i _ hd; omega
    | succ d' ih =>
      intro i hle hd
      cases d' with
      | zero => simpa using step i (by omega)
      | succ d'' =>
        have h1 : f i < f (i + (d'' + 1)) := ih i (by omega) (by omega)
        have h2 : f (i + (d'' + 1)) < f (i + (d'' + 1) + 1) := step (i + (d'' + 1)) (by omega)
        exact Nat.lt_trans h1 h2
  have h := chain (j - i) i (by omega) (by omega)
  rwa [show i + (j - i) = j by omega] at h

/-- Construct a `SymbolTable` directly from cumulative counts `P` of `update_multi_model`,
with sentinel `boundary n = 32768` and scaled interior entries `(2^31 / total * P i) >>> 16`. -/
def scaledCumTable (n total : Nat) (P : Nat → Nat)
    (htot : 0 < total) (htot32 : total < 32768)
    (h0 : P 0 = 0) (hlast : P n = total)
    (hstep : ∀ k, k < n → P k + 1 ≤ P (k + 1)) : SymbolTable where
  count := n
  boundary i := if i = n then 32768 else (2 ^ 31 / total * P i) >>> 16
  first := by
    have hne : 0 ≠ n := by
      intro h
      subst h
      omega
    simp [hne, h0]
  increasing := by
    intro i j hij hj
    have hi : i ≠ n := by omega
    simp only [hi, ↓reduceIte]
    split
    · subst j
      have hPi : P i < total := by
        have hmono : ∀ d k, k + d ≤ n → 1 ≤ d → P k < P (k + d) := by
          intro d
          induction d with
          | zero => intro k _ hd; omega
          | succ d' ih =>
            intro k hle hd
            cases d' with
            | zero =>
              have := hstep k (by omega)
              rw [show k + (0 + 1) = k + 1 by omega]
              omega
            | succ d'' =>
              have h1 := ih k (by omega) (by omega)
              have h2 := hstep (k + (d'' + 1)) (by omega)
              rw [show k + (d'' + 1 + 1) = k + (d'' + 1) + 1 by omega]
              omega
        have hlt := hmono (n - i) i (by omega) (by omega)
        rw [show i + (n - i) = n by omega, hlast] at hlt
        exact hlt
      exact scaled_cum_lt_max total (P i) htot htot32 hPi
    · exact scaled_cum_strict total n P htot htot32 hstep i j hij hj
end SymbolTable
end XuastcLaws
