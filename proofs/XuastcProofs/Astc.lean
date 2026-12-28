/-!
# ASTC LDR Decode Invariants (Theorems A1 & A2)

Formal verification of:
- **A1** (`spec/ASTC-LDR-Decode-Notes.md` §4, *Bilinear Weight-Grid Infill & Dual-Plane CCS*):
  Unsigned-underflow freedom, weight conservation (`w00 + w01 + w10 + w11 = 16`),
  zero-fraction boundary vanishing (`fs = 0 → w01 = 0 ∧ w11 = 0`, `ft = 0 → w10 = 0 ∧ w11 = 0`),
  infill range closure (`≤ 64`), and the full 14-block-size boundary lemma proving that
  for all 14 legal ASTC 2D block sizes, `js = gw - 1 → fs = 0` (and `jt = gh - 1 → ft = 0`),
  making bounds-clamped neighbor indexing `min (js + 1) (gw - 1)` provably lossless.
- **A2** (`spec/ASTC-LDR-Decode-Notes.md` §5, *Endpoint Interpolation (Linear `decode_unorm8` vs. sRGB)*):
  Exact mathematical equivalence between Khronos DFS v1.4 sRGB expansion `(c << 8) | 0x80`
  followed by `>> 8` and linear replicated expansion `(c << 8) | c` followed by rounded
  UNORM16→UNORM8 `(interp16 * 255 + 32768) / 65535`, for all `le, he ≤ 255` and `w ≤ 64`,
  plus `≤ 255` output closure.
-/

namespace XuastcProofs.Astc

/-! ## Theorem A1: Bilinear Weight-Grid Infill -/

/-- ASTC bilinear weight `w11 = (fs * ft + 8) >> 4` (`ASTC-LDR-Decode-Notes.md` §4). -/
def w11 (fs ft : Nat) : Nat := (fs * ft + 8) / 16

/-- ASTC bilinear weight `w10 = ft - w11` (`ASTC-LDR-Decode-Notes.md` §4). -/
def w10 (fs ft : Nat) : Nat := ft - w11 fs ft

/-- ASTC bilinear weight `w01 = fs - w11` (`ASTC-LDR-Decode-Notes.md` §4). -/
def w01 (fs ft : Nat) : Nat := fs - w11 fs ft

/-- ASTC bilinear weight `w00 = 16 + w11 - fs - ft` (`ASTC-LDR-Decode-Notes.md` §4). -/
def w00 (fs ft : Nat) : Nat := 16 + w11 fs ft - fs - ft

/-- A1(a): `w11 ≤ fs` for all fractional coordinates `fs, ft ≤ 15` (no underflow in `w01 = fs - w11`). -/
theorem a1_w11_le_fs (fs ft : Nat) (hft : ft ≤ 15) : w11 fs ft ≤ fs := by
  unfold w11
  have hmul : fs * ft ≤ fs * 15 := Nat.mul_le_mul_left fs hft
  omega

/-- A1(b): `w11 ≤ ft` for all fractional coordinates `fs, ft ≤ 15` (no underflow in `w10 = ft - w11`). -/
theorem a1_w11_le_ft (fs ft : Nat) (hfs : fs ≤ 15) : w11 fs ft ≤ ft := by
  unfold w11
  have hmul : fs * ft ≤ 15 * ft := Nat.mul_le_mul_right ft hfs
  omega

/-- A1(c): `16 + w11 ≥ fs + ft` for all `fs, ft ≤ 15` (no underflow in `w00 = 16 + w11 - fs - ft`). -/
theorem a1_w00_no_underflow (fs ft : Nat) (hfs : fs ≤ 15) (hft : ft ≤ 15) :
    fs + ft ≤ 16 + w11 fs ft := by
  unfold w11
  have hprod : 1 ≤ (16 - fs) * (16 - ft) :=
    Nat.mul_pos (by omega) (by omega)
  have hexpand : (16 - fs) * (16 - ft) + 16 * (fs + ft) = 256 + fs * ft := by
    have h1 : (16 - fs) * (16 - ft) = (16 - fs) * 16 - (16 - fs) * ft :=
      Nat.mul_sub_left_distrib (16 - fs) 16 ft
    have h2 : (16 - fs) * 16 = 256 - fs * 16 := Nat.mul_sub_right_distrib 16 fs 16
    have h3 : (16 - fs) * ft = 16 * ft - fs * ft := Nat.mul_sub_right_distrib 16 fs ft
    have h4 : fs * ft ≤ 16 * ft := Nat.mul_le_mul_right ft (by omega)
    have h5 : (16 - fs) * ft ≤ (16 - fs) * 16 := Nat.mul_le_mul_left (16 - fs) (by omega)
    omega
  omega

/-- A1(d): Partition of unity `w00 + w01 + w10 + w11 = 16` for all `fs, ft ≤ 15`. -/
theorem a1_weights_sum_16 (fs ft : Nat) (hfs : fs ≤ 15) (hft : ft ≤ 15) :
    w00 fs ft + w01 fs ft + w10 fs ft + w11 fs ft = 16 := by
  have h1 := a1_w11_le_fs fs ft hft
  have h2 := a1_w11_le_ft fs ft hfs
  have h3 := a1_w00_no_underflow fs ft hfs hft
  unfold w00 w01 w10
  omega

/-- A1(e): Zero horizontal fraction zeroes both right-neighbor weights (`w01 = 0 ∧ w11 = 0`). -/
theorem a1_fs_zero_vanish (ft : Nat) : w01 0 ft = 0 ∧ w11 0 ft = 0 := by
  unfold w01 w11
  simp

/-- A1(f): Zero vertical fraction zeroes both bottom-neighbor weights (`w10 = 0 ∧ w11 = 0`). -/
theorem a1_ft_zero_vanish (fs : Nat) : w10 fs 0 = 0 ∧ w11 fs 0 = 0 := by
  unfold w10 w11
  simp

/-- A1(g): Upsampled bilinear weight stays in `[0, 64]` whenever all 4 grid samples are in `[0, 64]`. -/
theorem a1_infill_le_64 (p00 p01 p10 p11 fs ft : Nat)
    (hp00 : p00 ≤ 64) (hp01 : p01 ≤ 64) (hp10 : p10 ≤ 64) (hp11 : p11 ≤ 64)
    (hfs : fs ≤ 15) (hft : ft ≤ 15) :
    (p00 * w00 fs ft + p01 * w01 fs ft + p10 * w10 fs ft + p11 * w11 fs ft + 8) / 16 ≤ 64 := by
  have hsum := a1_weights_sum_16 fs ft hfs hft
  have h00 : p00 * w00 fs ft ≤ 64 * w00 fs ft := Nat.mul_le_mul_right _ hp00
  have h01 : p01 * w01 fs ft ≤ 64 * w01 fs ft := Nat.mul_le_mul_right _ hp01
  have h10 : p10 * w10 fs ft ≤ 64 * w10 fs ft := Nat.mul_le_mul_right _ hp10
  have h11 : p11 * w11 fs ft ≤ 64 * w11 fs ft := Nat.mul_le_mul_right _ hp11
  omega

/-! ### 14-Block-Size Boundary Lemma (`js = gw - 1 → fs = 0`) -/

/-- All 14 legal ASTC 2D block sizes (`XUASTC-LDR-Specification.md` §System Header). -/
def legalAstcBlockSizes : List (Nat × Nat) :=
  [ (4, 4), (5, 4), (5, 5), (6, 5),
    (6, 6), (8, 5), (8, 6), (10, 5),
    (10, 6), (8, 8), (10, 8), (10, 10),
    (12, 10), (12, 12) ]

/-- Predicate: `d` is a legal ASTC 2D block axis dimension (`∈ {4, 5, 6, 8, 10, 12}`). -/
def isLegalBlockDim (d : Nat) : Prop :=
  d = 4 ∨ d = 5 ∨ d = 6 ∨ d = 8 ∨ d = 10 ∨ d = 12

/-- Every one of the 14 legal ASTC 2D block sizes has both width and height in `{4, 5, 6, 8, 10, 12}`. -/
theorem a1_legal_block_sizes_dims :
    ∀ p ∈ legalAstcBlockSizes, isLegalBlockDim p.1 ∧ isLegalBlockDim p.2 := by
  intro p hp
  simp only [legalAstcBlockSizes, List.mem_cons, List.not_mem_nil, or_false] at hp
  rcases hp with rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl <;>
    simp [isLegalBlockDim]

/-- Integer scale factor `ds = (1024 + (bw >> 1)) / (bw - 1)` (`ASTC-LDR-Decode-Notes.md` §4). -/
def infillScale (bw : Nat) : Nat := (1024 + bw / 2) / (bw - 1)

/-- Grid coordinate `gs = (ds * x * (gw - 1) + 32) >> 6` (`ASTC-LDR-Decode-Notes.md` §4). -/
def infillGs (bw gw x : Nat) : Nat := (infillScale bw * x * (gw - 1) + 32) / 64

/-- Integer grid index `js = gs >> 4` (`ASTC-LDR-Decode-Notes.md` §4). -/
def infillJs (bw gw x : Nat) : Nat := infillGs bw gw x / 16

/-- Fractional grid coordinate `fs = gs & 15` (`ASTC-LDR-Decode-Notes.md` §4). -/
def infillFs (bw gw x : Nat) : Nat := infillGs bw gw x % 16

private theorem infill_axis_helper (bw gw x : Nat)
    (hx : x < bw)
    (hlast_lo : 1024 * (gw - 1) ≤ infillScale bw * (bw - 1) * (gw - 1) + 32)
    (hlast_hi : infillScale bw * (bw - 1) * (gw - 1) + 32 < 1024 * (gw - 1) + 64)
    (hprev : infillScale bw * (bw - 2) * (gw - 1) + 32 < 1024 * (gw - 1)) :
    infillJs bw gw x ≤ gw - 1 ∧ (infillJs bw gw x = gw - 1 → infillFs bw gw x = 0) := by
  unfold infillJs infillFs infillGs
  by_cases hlast : x = bw - 1
  · subst hlast
    omega
  · have hxle : x ≤ bw - 2 := by omega
    have hmul : x * (gw - 1) ≤ (bw - 2) * (gw - 1) := Nat.mul_le_mul_right (gw - 1) hxle
    have hstep : infillScale bw * x * (gw - 1) ≤ infillScale bw * (bw - 2) * (gw - 1) := by
      rw [Nat.mul_assoc, Nat.mul_assoc]
      exact Nat.mul_le_mul_left _ hmul
    omega

private theorem infill_axis_bound_and_boundary (bw gw x : Nat)
    (hbw : isLegalBlockDim bw) (hgw_lo : 2 ≤ gw) (hgw_hi : gw ≤ bw) (hx : x < bw) :
    infillJs bw gw x ≤ gw - 1 ∧ (infillJs bw gw x = gw - 1 → infillFs bw gw x = 0) := by
  rcases hbw with rfl | rfl | rfl | rfl | rfl | rfl <;>
    exact infill_axis_helper _ gw x hx (by unfold infillScale; omega)
      (by unfold infillScale; omega) (by unfold infillScale; omega)

/-- A1(h): For all 14 legal ASTC 2D block sizes `(bw, bh)`, all legal grids `2 ≤ gw ≤ bw`,
    and all texels `0 ≤ x < bw`, the grid index is in-bounds (`js ≤ gw - 1`) and at the
    boundary `js = gw - 1` the fractional coordinate is strictly `0` (`fs = 0`). -/
theorem a1_boundary_14_block_sizes (bw bh gw x : Nat)
    (hsize : (bw, bh) ∈ legalAstcBlockSizes)
    (hgw_lo : 2 ≤ gw) (hgw_hi : gw ≤ bw) (hx : x < bw) :
    infillJs bw gw x ≤ gw - 1 ∧ (infillJs bw gw x = gw - 1 → infillFs bw gw x = 0) := by
  have hdim := (a1_legal_block_sizes_dims (bw, bh) hsize).1
  exact infill_axis_bound_and_boundary bw gw x hdim hgw_lo hgw_hi hx

/-- A1(i): Vertical counterpart for all 14 legal ASTC 2D block sizes `(bw, bh)`:
    `jt ≤ gh - 1` and `jt = gh - 1 → ft = 0`. -/
theorem a1_boundary_14_block_sizes_y (bw bh gh y : Nat)
    (hsize : (bw, bh) ∈ legalAstcBlockSizes)
    (hgh_lo : 2 ≤ gh) (hgh_hi : gh ≤ bh) (hy : y < bh) :
    infillJs bh gh y ≤ gh - 1 ∧ (infillJs bh gh y = gh - 1 → infillFs bh gh y = 0) := by
  have hdim := (a1_legal_block_sizes_dims (bw, bh) hsize).2
  exact infill_axis_bound_and_boundary bh gh y hdim hgh_lo hgh_hi hy

/-- A1(j): Lossless neighbor-clamping corollary (horizontal): whenever `js = gw - 1`,
    replacing out-of-bounds samples `p01, p11` with clamped samples `p01', p11'`
    yields the exact same bilinear sum. -/
theorem a1_clamp_lossless_x (bw bh gw x p00 p01 p01' p10 p11 p11' ft : Nat)
    (hsize : (bw, bh) ∈ legalAstcBlockSizes)
    (hgw_lo : 2 ≤ gw) (hgw_hi : gw ≤ bw) (hx : x < bw)
    (hjs : infillJs bw gw x = gw - 1) :
    let fs := infillFs bw gw x
    p00 * w00 fs ft + p01 * w01 fs ft + p10 * w10 fs ft + p11 * w11 fs ft =
    p00 * w00 fs ft + p01' * w01 fs ft + p10 * w10 fs ft + p11' * w11 fs ft := by
  have hfs0 : infillFs bw gw x = 0 :=
    (a1_boundary_14_block_sizes bw bh gw x hsize hgw_lo hgw_hi hx).2 hjs
  dsimp only
  rw [hfs0]
  have ⟨hw01, hw11⟩ := a1_fs_zero_vanish ft
  rw [hw01, hw11]
  simp

/-- A1(k): Lossless neighbor-clamping corollary (vertical): whenever `jt = gh - 1`,
    replacing out-of-bounds samples `p10, p11` with clamped samples `p10', p11'`
    yields the exact same bilinear sum. -/
theorem a1_clamp_lossless_y (bw bh gh y p00 p01 p10 p10' p11 p11' fs : Nat)
    (hsize : (bw, bh) ∈ legalAstcBlockSizes)
    (hgh_lo : 2 ≤ gh) (hgh_hi : gh ≤ bh) (hy : y < bh)
    (hjt : infillJs bh gh y = gh - 1) :
    let ft := infillFs bh gh y
    p00 * w00 fs ft + p01 * w01 fs ft + p10 * w10 fs ft + p11 * w11 fs ft =
    p00 * w00 fs ft + p01 * w01 fs ft + p10' * w10 fs ft + p11' * w11 fs ft := by
  have hft0 : infillFs bh gh y = 0 :=
    (a1_boundary_14_block_sizes_y bw bh gh y hsize hgh_lo hgh_hi hy).2 hjt
  dsimp only
  rw [hft0]
  have ⟨hw10, hw11⟩ := a1_ft_zero_vanish fs
  rw [hw10, hw11]
  simp

/-! ## Theorem A2: ASTC sRGB v1.4 Exact Equivalence -/

/-- Khronos DFS v1.4 sRGB channel interpolation: expand `c ↦ (c << 8) | 0x80`, interpolate, `>> 8`
    (`ASTC-LDR-Decode-Notes.md` §5). -/
def interpSrgbV14 (le he w : Nat) : Nat :=
  let c0 := le * 256 + 128
  let c1 := he * 256 + 128
  ((c0 * (64 - w) + c1 * w + 32) / 64) / 256

/-- Linear UNORM16 expansion `c ↦ (c << 8) | c = c * 257` followed by rounded UNORM16→UNORM8
    `(interp16 * 255 + 32768) / 65535` (`ASTC-LDR-Decode-Notes.md` §5). -/
def interpLinRoundedUnorm8 (le he w : Nat) : Nat :=
  let c0 := le * 257
  let c1 := he * 257
  let interp16 := (c0 * (64 - w) + c1 * w + 32) / 64
  (interp16 * 255 + 32768) / 65535

/-- Linear `decode_unorm8` (high byte of replicated interpolation) (`ASTC-LDR-Decode-Notes.md` §5). -/
def interpLinDecodeUnorm8 (le he w : Nat) : Nat :=
  let c0 := le * 257
  let c1 := he * 257
  ((c0 * (64 - w) + c1 * w + 32) / 64) / 256

private theorem interp_weighted_sum_le (le he w : Nat)
    (hle : le ≤ 255) (hhe : he ≤ 255) (hw : w ≤ 64) :
    le * (64 - w) + he * w ≤ 255 * 64 := by
  have h1 : le * (64 - w) ≤ 255 * (64 - w) := Nat.mul_le_mul_right (64 - w) hle
  have h2 : he * w ≤ 255 * w := Nat.mul_le_mul_right w hhe
  omega

/-- A2(a): Khronos DFS v1.4 sRGB `(le * 256 + 128)` interpolation followed by `>> 8` is
    symbolically identical to `(le * 257)` interpolation followed by rounded UNORM16→UNORM8
    `(interp16 * 255 + 32768) / 65535` for all `le, he ≤ 255` and `w ≤ 64`. -/
theorem a2_srgb_v14_eq_rounded_unorm8 (le he w : Nat)
    (hle : le ≤ 255) (hhe : he ≤ 255) (hw : w ≤ 64) :
    interpSrgbV14 le he w = interpLinRoundedUnorm8 le he w := by
  have hS : le * (64 - w) + he * w ≤ 255 * 64 := interp_weighted_sum_le le he w hle hhe hw
  unfold interpSrgbV14 interpLinRoundedUnorm8
  have hlin_srgb :
      (le * 256 + 128) * (64 - w) + (he * 256 + 128) * w + 32 =
      256 * (le * (64 - w) + he * w) + 8224 := by
    have h1 : (le * 256 + 128) * (64 - w) = 256 * (le * (64 - w)) + 128 * (64 - w) := by
      rw [Nat.add_mul, Nat.mul_comm le 256, Nat.mul_assoc]
    have h2 : (he * 256 + 128) * w = 256 * (he * w) + 128 * w := by
      rw [Nat.add_mul, Nat.mul_comm he 256, Nat.mul_assoc]
    rw [h1, h2]
    omega
  have hlin_257 :
      (le * 257) * (64 - w) + (he * 257) * w + 32 =
      257 * (le * (64 - w) + he * w) + 32 := by
    have h1 : (le * 257) * (64 - w) = 257 * (le * (64 - w)) := by
      rw [Nat.mul_comm le 257, Nat.mul_assoc]
    have h2 : (he * 257) * w = 257 * (he * w) := by
      rw [Nat.mul_comm he 257, Nat.mul_assoc]
    rw [h1, h2]
    omega
  dsimp only
  rw [hlin_srgb, hlin_257]
  omega

/-- A2(b): sRGB v1.4 interpolated output is closed in `[0, 255]`. -/
theorem a2_srgb_v14_le_255 (le he w : Nat)
    (hle : le ≤ 255) (hhe : he ≤ 255) (hw : w ≤ 64) :
    interpSrgbV14 le he w ≤ 255 := by
  have hS : le * (64 - w) + he * w ≤ 255 * 64 := interp_weighted_sum_le le he w hle hhe hw
  unfold interpSrgbV14
  have hlin_srgb :
      (le * 256 + 128) * (64 - w) + (he * 256 + 128) * w + 32 =
      256 * (le * (64 - w) + he * w) + 8224 := by
    have h1 : (le * 256 + 128) * (64 - w) = 256 * (le * (64 - w)) + 128 * (64 - w) := by
      rw [Nat.add_mul, Nat.mul_comm le 256, Nat.mul_assoc]
    have h2 : (he * 256 + 128) * w = 256 * (he * w) + 128 * w := by
      rw [Nat.add_mul, Nat.mul_comm he 256, Nat.mul_assoc]
    rw [h1, h2]
    omega
  dsimp only
  rw [hlin_srgb]
  omega

/-- A2(c): Linear `decode_unorm8` output is also closed in `[0, 255]`. -/
theorem a2_lin_decode_unorm8_le_255 (le he w : Nat)
    (hle : le ≤ 255) (hhe : he ≤ 255) (hw : w ≤ 64) :
    interpLinDecodeUnorm8 le he w ≤ 255 := by
  have hS : le * (64 - w) + he * w ≤ 255 * 64 := interp_weighted_sum_le le he w hle hhe hw
  unfold interpLinDecodeUnorm8
  have hlin_257 :
      (le * 257) * (64 - w) + (he * 257) * w + 32 =
      257 * (le * (64 - w) + he * w) + 32 := by
    have h1 : (le * 257) * (64 - w) = 257 * (le * (64 - w)) := by
      rw [Nat.mul_comm le 257, Nat.mul_assoc]
    have h2 : (he * 257) * w = 257 * (he * w) := by
      rw [Nat.mul_comm he 257, Nat.mul_assoc]
    rw [h1, h2]
    omega
  dsimp only
  rw [hlin_257]
  omega

end XuastcProofs.Astc
