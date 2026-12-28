/-!
# ASTC LDR Endpoint Conversion & Base+Offset Invariants (Theorem A20)

Formal verification of **A20** (`spec/XUASTC-LDR-Endpoint-Conversion-for-DPCM-Prediction.md`
§Bit transfer, §`decode_endpoints()`, §`blue_contract_enc()`, §`pack_base_offset()`):
- `bit_transfer_signed_dec` / `bit_transfer_signed_enc` exact left-inverse on `[-32, 31] × [0, 255]`,
  exact right-inverse on even byte pairs in `[0, 255] × [0, 255]` (and exact bit-0 clearing on all
  byte pairs), proving they form an exact bijection between `[-32, 31] × [0, 255]` and
  `{0, 2, …, 254} × {0, 2, …, 254}`.
- `blue_contract` Euclidean floor-division-by-2 (`(-1) >> 1 = -1 ≠ 0`, contrasting truncating `/ 2`),
  and exact round-trip identity `blueContract (blueContractEnc r g b a) = (r, g, b, a)` whenever
  unclamped.
- `pack_base_offset()` `s == 0` reachability theorem: for `dr, dg, db ∈ [-32, 31]` with
  `dr + dg + db = 0`, necessarily `db > -32 ∨ dr > -32`, proving both `else if (dg > -32)`
  and `else assert(0)` are mathematically unreachable and decrementing yields `sum = -1 < 0`
  within `[-32, 31]`.
-/

namespace XuastcProofs.Endpoints

/-! ## `bit_transfer_signed_dec` and `bit_transfer_signed_enc` -/

/-- Spec `bit_transfer_signed_dec(a, b)` on `a, b ∈ [0, 255]`
    (`XUASTC-LDR-Endpoint-Conversion-for-DPCM-Prediction.md` §Bit transfer). -/
def bitTransferSignedDec (a b : Int) : Int × Int :=
  let b' := b / 2 + (if a ≥ 128 then 128 else 0)
  let a6 := (a / 2) % 64
  let a' := if a6 ≥ 32 then a6 - 64 else a6
  (a', b')

/-- Spec `bit_transfer_signed_enc(a, b)` on `a ∈ [-32, 31], b ∈ [0, 255]`
    (`XUASTC-LDR-Endpoint-Conversion-for-DPCM-Prediction.md` §Bit transfer). -/
def bitTransferSignedEnc (a b : Int) : Int × Int :=
  let b' := (b * 2) % 256
  let a6 := a % 64
  let a' := a6 * 2 + (if b ≥ 128 then 128 else 0)
  (a', b')

/-- A20(a): Output bounds of `bit_transfer_signed_dec` on `[0, 255] × [0, 255]`:
    `a' ∈ [-32, 31]` and `b' ∈ [0, 255]`. -/
theorem a20_bit_transfer_dec_bounds (a b : Int)
    (_ha0 : 0 ≤ a) (_ha1 : a ≤ 255) (hb0 : 0 ≤ b) (hb1 : b ≤ 255) :
    let (a', b') := bitTransferSignedDec a b;
    -32 ≤ a' ∧ a' ≤ 31 ∧ 0 ≤ b' ∧ b' ≤ 255 := by
  unfold bitTransferSignedDec
  dsimp only
  omega

/-- A20(b): Output bounds and parity of `bit_transfer_signed_enc`:
    both outputs lie in `[0, 255]` and are even (bit 0 clear) for all `a, b : Int`. -/
theorem a20_bit_transfer_enc_bounds (a b : Int) :
    let (a', b') := bitTransferSignedEnc a b
    0 ≤ a' ∧ a' ≤ 255 ∧ a' % 2 = 0 ∧
    0 ≤ b' ∧ b' ≤ 255 ∧ b' % 2 = 0 := by
  unfold bitTransferSignedEnc
  dsimp only
  omega

/-- A20(c): Exact left-inverse: `dec (enc (a, b)) = (a, b)` for all `(a, b) ∈ [-32, 31] × [0, 255]`. -/
theorem a20_bit_transfer_dec_enc (a b : Int)
    (ha0 : -32 ≤ a) (ha1 : a ≤ 31) (hb0 : 0 ≤ b) (hb1 : b ≤ 255) :
    let (a1, b1) := bitTransferSignedEnc a b
    bitTransferSignedDec a1 b1 = (a, b) := by
  unfold bitTransferSignedEnc bitTransferSignedDec
  dsimp only
  simp only [Prod.mk.injEq]
  constructor <;> omega

/-- A20(d): Exact right-inverse on even byte pairs: `enc (dec (a, b)) = (a, b)` for all
    `a, b ∈ [0, 255]` with `a % 2 = 0` and `b % 2 = 0`. -/
theorem a20_bit_transfer_enc_dec_even (a b : Int)
    (ha0 : 0 ≤ a) (ha1 : a ≤ 255) (hb0 : 0 ≤ b) (hb1 : b ≤ 255)
    (ha_even : a % 2 = 0) (hb_even : b % 2 = 0) :
    let (a1, b1) := bitTransferSignedDec a b
    bitTransferSignedEnc a1 b1 = (a, b) := by
  unfold bitTransferSignedDec bitTransferSignedEnc
  dsimp only
  simp only [Prod.mk.injEq]
  constructor <;> omega

/-- A20(e): On arbitrary `(a, b) ∈ [0, 255] × [0, 255]`, `enc (dec (a, b))` clears bit 0 of each byte. -/
theorem a20_bit_transfer_enc_dec_general (a b : Int)
    (ha0 : 0 ≤ a) (ha1 : a ≤ 255) (hb0 : 0 ≤ b) (hb1 : b ≤ 255) :
    let (a1, b1) := bitTransferSignedDec a b
    bitTransferSignedEnc a1 b1 = (a - a % 2, b - b % 2) := by
  unfold bitTransferSignedDec bitTransferSignedEnc
  dsimp only
  simp only [Prod.mk.injEq]
  constructor <;> omega

/-! ## `blue_contract` Euclidean Floor Division & Unclamped Round-Trip -/

/-- ASTC `blue_contract(r, g, b, a)` using arithmetic right shift (floor division by 2, `Int.fdiv`)
    (`XUASTC-LDR-Endpoint-Conversion-for-DPCM-Prediction.md` §`decode_endpoints()`). -/
def blueContract (r g b a : Int) : Int × Int × Int × Int :=
  (Int.fdiv (r + b) 2, Int.fdiv (g + b) 2, b, a)

/-- Clamped `blue_contract_enc(r, g, b, a)` specialized to `encoded_b = b` (as used in
    `pack_base_offset()` and `BISE_256_LEVELS`; Direct RGB/RGBA conversion passes quantized+dequantized
    blue as `encoded_b`), returning `(encoded, didClamp)`
    (`XUASTC-LDR-Endpoint-Conversion-for-DPCM-Prediction.md` §`blue_contract_enc()`). -/
def blueContractEnc (r g b a : Int) : (Int × Int × Int × Int) × Bool :=
  let tr := 2 * r - b
  let tg := 2 * g - b
  let didClamp := decide (tr < 0 ∨ tr > 255 ∨ tg < 0 ∨ tg > 255)
  let er := max 0 (min 255 tr)
  let eg := max 0 (min 255 tg)
  ((er, eg, b, a), didClamp)

/-- A20(f): Floor division `(-1) >> 1 = -1` differs from truncating C integer division `(-1) / 2 = 0`
    (`ASTC-LDR-Decode-Notes.md` §5 warning). -/
theorem a20_blue_contract_floor_vs_trunc :
    Int.fdiv (-1) 2 = -1 ∧ Int.tdiv (-1) 2 = 0 ∧ Int.fdiv (-1) 2 ≠ Int.tdiv (-1) 2 := by
  decide

private theorem int_fdiv_two_mul (x : Int) : Int.fdiv (2 * x) 2 = x := by
  rw [Int.fdiv_eq_ediv_of_nonneg _ (by decide)]
  omega

/-- A20(g): Exact algebraic round-trip of `blue_contract` on unclamped `(2r - b, 2g - b, b, a)`. -/
theorem a20_blue_contract_roundtrip_unclamped (r g b a : Int) :
    blueContract (2 * r - b) (2 * g - b) b a = (r, g, b, a) := by
  unfold blueContract
  have hr : (2 * r - b) + b = 2 * r := by omega
  have hg : (2 * g - b) + b = 2 * g := by omega
  rw [hr, hg, int_fdiv_two_mul r, int_fdiv_two_mul g]

/-- A20(h): When `blueContractEnc` does not clamp (`didClamp = false`), `blueContract`
    recovers `(r, g, b, a)` exactly. -/
theorem a20_blue_contract_enc_dec_when_unclamped (r g b a : Int)
    (hno : (blueContractEnc r g b a).2 = false) :
    let (er, eg, eb, ea) := (blueContractEnc r g b a).1
    blueContract er eg eb ea = (r, g, b, a) := by
  unfold blueContractEnc at hno ⊢
  dsimp only at hno ⊢
  have hnot : ¬(2 * r - b < 0 ∨ 2 * r - b > 255 ∨ 2 * g - b < 0 ∨ 2 * g - b > 255) := by
    simpa [decide_eq_false_iff_not] using hno
  have her : max 0 (min 255 (2 * r - b)) = 2 * r - b := by omega
  have heg : max 0 (min 255 (2 * g - b)) = 2 * g - b := by omega
  rw [her, heg]
  exact a20_blue_contract_roundtrip_unclamped r g b a

/-! ## `pack_base_offset()` `s == 0` Unreachability Theorem -/

/-- A20(i): In `pack_base_offset()`, whenever clamped RGB deltas `dr, dg, db ∈ [-32, 31]`
    satisfy `dr + dg + db = 0`, at least one of `db > -32` or `dr > -32` holds, proving
    `else if (dg > -32)` and `else assert(0)` are mathematically unreachable. -/
theorem a20_pack_base_offset_zero_sum (dr dg db : Int)
    (hdr0 : -32 ≤ dr) (hdr1 : dr ≤ 31)
    (hdg0 : -32 ≤ dg) (hdg1 : dg ≤ 31)
    (hdb0 : -32 ≤ db) (hdb1 : db ≤ 31)
    (hsum : dr + dg + db = 0) :
    db > -32 ∨ dr > -32 := by
  omega

/-- A20(j): The `s == 0` nudge branch preserves `[-32, 31]` on all three channels and forces
    a negative sum (`-1 < 0`). -/
theorem a20_pack_base_offset_nudge_valid (dr dg db : Int)
    (hdr0 : -32 ≤ dr) (hdr1 : dr ≤ 31)
    (hdg0 : -32 ≤ dg) (hdg1 : dg ≤ 31)
    (hdb0 : -32 ≤ db) (hdb1 : db ≤ 31)
    (hsum : dr + dg + db = 0) :
    let (dr', dg', db') := if db > -32 then (dr, dg, db - 1) else (dr - 1, dg, db);
    -32 ≤ dr' ∧ dr' ≤ 31 ∧ -32 ≤ dg' ∧ dg' ≤ 31 ∧ -32 ≤ db' ∧ db' ≤ 31 ∧
    dr' + dg' + db' = -1 := by
  by_cases h : db > -32 <;> simp only [h, ↓reduceIte] <;> omega

end XuastcProofs.Endpoints
