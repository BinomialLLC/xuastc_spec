import Init

/-! # Endpoint prediction, integer reconstruction and blue contraction

Endpoint Conversion for DPCM Prediction, pack_base_offset and
requantize_ise_endpoints. This module complements upstream A20. It focuses on
why the symmetric fallback cannot exhaust both orderings, and on what a
direct-mode correction can guarantee when quantization creates a tie. -/
set_option autoImplicit false
namespace XuastcLaws.Endpoints

def symmetric (x : Int) : Int := max (-31) (min 31 x)
def deltaSum (x y z : Int) := symmetric x + symmetric y + symmetric z

theorem symmetric_odd (x : Int) : symmetric (-x) = -symmetric x := by
  unfold symmetric
  omega

theorem reversed_sum (x y z : Int) :
    deltaSum (-x) (-y) (-z) = -deltaSum x y z := by
  simp only [deltaSum,symmetric_odd]
  omega

/-- After switching the lower clamp from -32 to -31 on pass three,
swapping the two endpoints reverses the sign of every nonzero sum.
A zero sum needs either no correction or a one-unit decrement. -/
theorem final_passes (x y z : Int) (bc : Bool) :
    let s := deltaSum x y z
    let t := deltaSum (-x) (-y) (-z)
    (decide (s < 0) = bc) ∨ (decide (t < 0) = bc) ∨
    (bc = true ∧ s = 0 ∧ -32 ≤ symmetric z - 1 ∧
      symmetric x + symmetric y + (symmetric z - 1) = -1) := by
  rw [reversed_sum]
  have hz : -32 ≤ symmetric z - 1 := by unfold symmetric; omega
  have es : symmetric x + symmetric y + (symmetric z - 1) = deltaSum x y z - 1 := by
    unfold deltaSum
    omega
  cases bc <;> simp [hz,es] <;> omega

/-- The asymmetric clamp does not have the symmetry used above. -/
theorem asymmetric_witness :
    max (-32 : Int) (min 31 (-32)) ≠ -(max (-32 : Int) (min 31 32)) := by decide

theorem transfer_preserves_sign (a b : Nat) (same : a/64 = b/64) :
    a/128 = b/128 ∧ ((a/2)%64 ≥ 32 ↔ (b/2)%64 ≥ 32) := by omega

/-- Portable ASTC `bit_transfer_signed_dec(a = delta, b = base)` in exact integer arithmetic:
transfers bit 7 of `a` into bit 7 of `b`, and sign-extends bits `6..1` of `a` into `[-32, 31]`. -/
def bitTransferDec (a b : Nat) : Int × Nat :=
  let b' := b / 2 + (a / 128) * 128
  let raw := (a / 2) % 64
  let a' : Int := if raw ≥ 32 then (raw : Int) - 64 else (raw : Int)
  (a', b')

/-- Portable ASTC `bit_transfer_signed_enc(a = signed delta, b = base)` inverse. -/
def bitTransferEnc (a : Int) (b : Nat) : Nat × Nat :=
  let bit := b / 128
  let b' := (b * 2) % 256
  let a6 : Nat := Int.toNat (a % 64)
  let a' := a6 * 2 + bit * 128
  (a', b')

theorem bitTransferDec_bounds (a b : Nat) (ha : a < 256) (hb : b < 256) :
    let p := bitTransferDec a b
    (-32 : Int) ≤ p.1 ∧ p.1 ≤ 31 ∧ p.2 < 256 := by
  unfold bitTransferDec
  dsimp only
  split <;> omega

theorem bitTransferEnc_bounds (a : Int) (b : Nat) (hb : b < 256) :
    let p := bitTransferEnc a b
    p.1 < 256 ∧ p.2 < 256 := by
  unfold bitTransferEnc
  dsimp only
  omega

theorem bitTransferDec_enc (a : Int) (b : Nat) (ha1 : -32 ≤ a) (ha2 : a ≤ 31) :
    let p := bitTransferEnc a b
    bitTransferDec p.1 p.2 = (a, b) := by
  unfold bitTransferEnc bitTransferDec
  dsimp only
  split <;> apply Prod.ext <;> omega

theorem bitTransferEnc_dec_even (a b : Nat) (hb : b < 256)
    (hae : a % 2 = 0) (hbe : b % 2 = 0) :
    let p := bitTransferDec a b
    bitTransferEnc p.1 p.2 = (a, b) := by
  unfold bitTransferDec bitTransferEnc
  dsimp only
  split <;> apply Prod.ext <;> omega

theorem offset_bounds (base : Nat) (d : Int) (hb : base ≤ 255) (hd : -32 ≤ d ∧ d ≤ 31) :
    -32 ≤ (base : Int)+d ∧ (base : Int)+d ≤ 286 := by omega

/-- Int division by a positive divisor rounds down. Truncation toward
zero can change a negative intermediate. -/
theorem signed_division :
    (-3 : Int)/2 = Int.ediv (-3) 2 ∧ (-3 : Int)/2 = -2 ∧ Int.tdiv (-3) 2 = -1 := by
  decide

/-- Clamping a negative signed sum before contracting the channels can
change a decoded byte. This uses Euclidean division throughout. -/
theorem early_clamp_witness :
    max 0 (((-3 : Int) + 5)/2) ≠ (max 0 (-3 : Int) + 5)/2 := by decide

/-- Moving one positive high component down by any legal step breaks a tie
in the contraction direction. -/
theorem direct_tie (low r g b r' : Nat) (tie : low = r+g+b) (smaller : r' < r) :
    r'+g+b < low := by omega

theorem positive_component (r g b : Nat) (h : 0 < r+g+b) :
    0 < r ∨ 0 < g ∨ 0 < b := by omega

theorem zero_tie (lo hi v : Nat) (eq : lo = hi) (step : 0 < v) :
    hi < lo+v := by omega

/-- RGB base-scale projection in the general conversion branch. -/
theorem projected_scale (dot square : Nat) (hs : 0 < square) :
    let clamped := min 1020 (dot*1024/square)
    (clamped+2)/4 = min 255 ((dot*1024/square+2)/4) ∧
    (clamped+2)/4 ≤ 255 ∧ (dot = square → (clamped+2)/4 = 255) := by
  have eq : dot = square → dot*1024/square = 1024 := by
    intro h
    rw [h,Nat.mul_div_cancel_left _ hs]
  omega
end XuastcLaws.Endpoints
