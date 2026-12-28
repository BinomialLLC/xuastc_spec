/-!
# In-Loop 5-Tap CPU Deblocking Filter Invariants (Theorem A18)

Formal verification of **A18** (`spec/Shader-and-In-Loop-Deblocking.md` §Two Ways to Deblock,
*The CPU filter, exactly*):
- 5-tap corner kernel `(p0 + 2*p1 + p2 + p3 + p4 + 3) / 6 ≤ 255` closure on 8-bit channels.
- 3-tap edge kernel `(p0 + p1 + p2 + 1) / 3 ≤ 255` closure on 8-bit channels.
- Exact rational-arithmetic proof that the `float32(1.0f / 6.0f)` corner constant
  (`min 255 ((s * 11184811 + 2^25) / 2^26)`, since IEEE-754 `float32(1/6) = 11184811 / 2^26`)
  equals `(s + 3) / 6` for every reachable corner sum `0 ≤ s ≤ 1530` (exact rational multiply-add
  model; intermediate binary32 round-to-nearest-even roundings are not formalized here).
-/

namespace XuastcProofs.Deblocking

/-- 5-tap corner deblocking filter `(p0 + 2*p1 + p2 + p3 + p4 + 3) / 6`. -/
def deblockCornerInt (p0 p1 p2 p3 p4 : Nat) : Nat :=
  (p0 + 2 * p1 + p2 + p3 + p4 + 3) / 6

/-- 3-tap horizontal/vertical edge deblocking filter `(p0 + p1 + p2 + 1) / 3`. -/
def deblockEdgeInt (p0 p1 p2 : Nat) : Nat :=
  (p0 + p1 + p2 + 1) / 3

/-- Exact rational model of IEEE-754 `float32(1/6) = 11184811 / 2^26` rounded to nearest integer
    and clamped to `255`: `min 255 ((s * 11184811 + 2^25) / 2^26)`. -/
def deblockCornerFloat32Exact (s : Nat) : Nat :=
  min 255 ((s * 11184811 + 33554432) / 67108864)

/-- A18(a): 5-tap corner filter output is closed in `[0, 255]` for all 8-bit inputs. -/
theorem a18_corner_le_255 (p0 p1 p2 p3 p4 : Nat)
    (h0 : p0 ≤ 255) (h1 : p1 ≤ 255) (h2 : p2 ≤ 255) (h3 : p3 ≤ 255) (h4 : p4 ≤ 255) :
    deblockCornerInt p0 p1 p2 p3 p4 ≤ 255 := by
  unfold deblockCornerInt
  omega

/-- A18(b): 3-tap edge filter output is closed in `[0, 255]` for all 8-bit inputs. -/
theorem a18_edge_le_255 (p0 p1 p2 : Nat)
    (h0 : p0 ≤ 255) (h1 : p1 ≤ 255) (h2 : p2 ≤ 255) :
    deblockEdgeInt p0 p1 p2 ≤ 255 := by
  unfold deblockEdgeInt
  omega

/-- A18(c): Exact symbolic proof that `float32(1/6)` rounding
    `min 255 ((s * 11184811 + 2^25) / 2^26)` matches `(s + 3) / 6` for every `s ≤ 1530`
    (covering all 8-bit 5-tap corner sums `p0 + 2*p1 + p2 + p3 + p4 ≤ 6 * 255 = 1530`). -/
theorem a18_corner_float32_eq_int (s : Nat) (hs : s ≤ 1530) :
    deblockCornerFloat32Exact s = (s + 3) / 6 := by
  unfold deblockCornerFloat32Exact
  omega

/-- A18(d): End-to-end equivalence on 5-tap 8-bit corner pixels. -/
theorem a18_corner_pixels_float32_eq_int (p0 p1 p2 p3 p4 : Nat)
    (h0 : p0 ≤ 255) (h1 : p1 ≤ 255) (h2 : p2 ≤ 255) (h3 : p3 ≤ 255) (h4 : p4 ≤ 255) :
    deblockCornerFloat32Exact (p0 + 2 * p1 + p2 + p3 + p4) =
      deblockCornerInt p0 p1 p2 p3 p4 := by
  unfold deblockCornerInt
  exact a18_corner_float32_eq_int _ (by omega)

end XuastcProofs.Deblocking
