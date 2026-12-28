/-!
# XUASTC LDR Range Coder & Adaptive Model Invariants (Theorems A4, A5, A6, A7)

Formal verification of:
- **A4** (`spec/XUASTC-LDR-Range-Coding.md` §Renormalization):
  `renorm` terminates in `≤ 3` byte-shift steps whenever `0 < l.toNat`, reaches `≥ 2^24`
  (`ARITH_MIN_LEN`) without 32-bit wraparound, and `l = 0` is a fixed point (justifying the
  mandatory zero-length guard).
- **A5** (`spec/XUASTC-LDR-Range-Coding.md` §Mid-Level: Basic Decoding Operations):
  `get_bits(n)` for `1 ≤ n ≤ 20` and `l.toNat ≥ 2^24` guarantees `(l >>> n).toNat > 0`
  (zero division impossible); `get_bit` unconditionally returns `0` or `1`; explicit non-conformant-input
  counterexamples `0xFFFFFFFF / (0xFFFFFFFF >>> 1) = 2 ≥ 2^1`,
  `0xFFFFFFFF / (0xFFFFFFFF >>> 16) = 65537 ≥ 2^16`, and unrenormalized
  `0x00003FFF >>> 16 = 0` (divide-by-zero hazard).
- **A6** (`spec/XUASTC-LDR-Range-Coding.md` §Binary Model `update_binary_model`):
  Halving + `bit0_count == bit_count → bit_count += 1` fixup preserves `1 ≤ b0' < b'' < 8192`,
  prevents 32-bit overflow in `b0' * scale`, and guarantees `0 < bit0_prob < 8192`.
- **A7** (`spec/XUASTC-LDR-Range-Coding.md` §Multi-Symbol Model `update_multi_model`):
  Halving on `2 ≤ n ≤ 2048` with `f_i ≥ 1` preserves `f_i ≥ 1`, strictly decreases `total`
  whenever `total ≥ 32768`, terminates with `n ≤ total' < 32768`, and `scale = 2^31 / total'`
  satisfies `scale * f_i ≥ 2^16`, proving `cum_sym_freqs` is strictly increasing from `0` to `32768`.
-/

namespace XuastcProofs.RangeCoder

/-- `ARITH_MIN_LEN = 1 << 24 = 16777216` (`XUASTC-LDR-Range-Coding.md` §Lowest Level). -/
def ARITH_MIN_LEN : Nat := 16777216

/-- `BM_LEN_SHIFT = 13`, `BM_MAX_COUNT = 1 << 13 = 8192` (`XUASTC-LDR-Range-Coding.md` §Lowest Level). -/
def BM_MAX_COUNT : Nat := 8192

/-- `DM_LEN_SHIFT = 15`, `DM_MAX_COUNT = 1 << 15 = 32768` (`XUASTC-LDR-Range-Coding.md` §Lowest Level). -/
def DM_MAX_COUNT : Nat := 32768

/-- `ARITH_MAX_SYMS = 2048` (`XUASTC-LDR-Range-Coding.md` §Lowest Level). -/
def ARITH_MAX_SYMS : Nat := 2048

/-! ## Theorem A4: Renormalization Termination & Range Guarantee -/

private theorem uint32_shl8_toNat (l : UInt32) (hl : l.toNat < ARITH_MIN_LEN) :
    (l <<< (8 : UInt32)).toNat = l.toNat * 256 := by
  have h1 : (l <<< (8 : UInt32)).toNat = (l.toNat * 256) % 4294967296 := by
    simp [UInt32.toNat_shiftLeft, Nat.shiftLeft_eq]
  rw [h1]
  unfold ARITH_MIN_LEN at hl
  omega

/-- Exact step count of `renorm` on non-zero `l : UInt32`. -/
def renormSteps (l : UInt32) : Nat :=
  if l.toNat ≥ ARITH_MIN_LEN then 0
  else if l.toNat ≥ 65536 then 1
  else if l.toNat ≥ 256 then 2
  else 3

/-- Iterated `renorm` byte-shifting loop on `length : UInt32`. -/
def renormIter : Nat → UInt32 → UInt32
  | 0, l => l
  | k + 1, l =>
    if l.toNat < ARITH_MIN_LEN then renormIter k (l <<< (8 : UInt32)) else l

/-- Well-founded `renorm` matching the spec `while dec.length < ARITH_MIN_LEN: dec.length <<= 8`. -/
def renormLen (l : UInt32) (hl : 0 < l.toNat) : UInt32 :=
  if hlt : l.toNat < ARITH_MIN_LEN then
    have hshl : (l <<< (8 : UInt32)).toNat = l.toNat * 256 := uint32_shl8_toNat l hlt
    have hpos : 0 < (l <<< (8 : UInt32)).toNat := by omega
    renormLen (l <<< (8 : UInt32)) hpos
  else
    l
termination_by ARITH_MIN_LEN - l.toNat
decreasing_by
  have _hshl : (l <<< (8 : UInt32)).toNat = l.toNat * 256 := uint32_shl8_toNat l hlt
  omega

/-- A4(a): `renormSteps l ≤ 3` always. -/
theorem a4_renorm_steps_le_3 (l : UInt32) : renormSteps l ≤ 3 := by
  unfold renormSteps
  by_cases h0 : l.toNat ≥ ARITH_MIN_LEN
  · simp [h0]
  · simp only [h0, ↓reduceIte]
    by_cases h1 : l.toNat ≥ 65536
    · simp [h1]
    · simp only [h1, ↓reduceIte]
      by_cases h2 : l.toNat ≥ 256 <;> simp [h2]

/-- A4(b): Running at most 3 iterations of `renorm` on any `l : UInt32` with `0 < l.toNat`
    reaches `≥ ARITH_MIN_LEN` (`2^24`), equals `renormIter (renormSteps l) l`, and equals
    `l.toNat * 256 ^ (renormSteps l)` with zero 32-bit wraparound. -/
theorem a4_renorm_reaches_min_len (l : UInt32) (hl : 0 < l.toNat) :
    ARITH_MIN_LEN ≤ (renormIter 3 l).toNat ∧
    renormIter 3 l = renormIter (renormSteps l) l ∧
    (renormIter 3 l).toNat = l.toNat * 256 ^ (renormSteps l) := by
  by_cases h0 : ARITH_MIN_LEN ≤ l.toNat
  · have hsteps : renormSteps l = 0 := by unfold renormSteps; simp [h0]
    have hnot : ¬ (l.toNat < ARITH_MIN_LEN) := by omega
    simp [renormIter, hnot, hsteps, h0]
  · have hlt0 : l.toNat < ARITH_MIN_LEN := by omega
    have hshl1 : (l <<< (8 : UInt32)).toNat = l.toNat * 256 := uint32_shl8_toNat l hlt0
    by_cases h1 : 65536 ≤ l.toNat
    · have hsteps : renormSteps l = 1 := by unfold renormSteps; simp [h0, h1]
      have hl1ge : ARITH_MIN_LEN ≤ (l <<< (8 : UInt32)).toNat := by unfold ARITH_MIN_LEN; omega
      have hnot1 : ¬ ((l <<< (8 : UInt32)).toNat < ARITH_MIN_LEN) := by omega
      have hiter : renormIter 3 l = l <<< (8 : UInt32) := by
        simp only [renormIter, hlt0, hnot1, ↓reduceIte]
      have hiterS : renormIter 1 l = l <<< (8 : UInt32) := by
        simp only [renormIter, hlt0, ↓reduceIte]
      rw [hsteps, hiter, hiterS, hshl1]
      exact ⟨by unfold ARITH_MIN_LEN; omega, rfl, by omega⟩
    · have hlt1 : (l <<< (8 : UInt32)).toNat < ARITH_MIN_LEN := by unfold ARITH_MIN_LEN; omega
      have hshl2 : (l <<< (8 : UInt32) <<< (8 : UInt32)).toNat = (l <<< (8 : UInt32)).toNat * 256 :=
        uint32_shl8_toNat (l <<< (8 : UInt32)) hlt1
      by_cases h2 : 256 ≤ l.toNat
      · have hsteps : renormSteps l = 2 := by unfold renormSteps; simp [h0, h1, h2]
        have hl2ge : ARITH_MIN_LEN ≤ (l <<< (8 : UInt32) <<< (8 : UInt32)).toNat := by
          unfold ARITH_MIN_LEN; omega
        have hnot2 : ¬ ((l <<< (8 : UInt32) <<< (8 : UInt32)).toNat < ARITH_MIN_LEN) := by omega
        have hiter : renormIter 3 l = l <<< (8 : UInt32) <<< (8 : UInt32) := by
          simp only [renormIter, hlt0, hlt1, hnot2, ↓reduceIte]
        have hiterS : renormIter 2 l = l <<< (8 : UInt32) <<< (8 : UInt32) := by
          simp only [renormIter, hlt0, hlt1, ↓reduceIte]
        rw [hsteps, hiter, hiterS, hshl2, hshl1]
        exact ⟨by unfold ARITH_MIN_LEN; omega, rfl, by omega⟩
      · have hsteps : renormSteps l = 3 := by unfold renormSteps; simp [h0, h1, h2]
        have hlt2 : (l <<< (8 : UInt32) <<< (8 : UInt32)).toNat < ARITH_MIN_LEN := by
          unfold ARITH_MIN_LEN; omega
        have hshl3 : (l <<< (8 : UInt32) <<< (8 : UInt32) <<< (8 : UInt32)).toNat =
            (l <<< (8 : UInt32) <<< (8 : UInt32)).toNat * 256 :=
          uint32_shl8_toNat (l <<< (8 : UInt32) <<< (8 : UInt32)) hlt2
        have hiter : renormIter 3 l = l <<< (8 : UInt32) <<< (8 : UInt32) <<< (8 : UInt32) := by
          simp only [renormIter, hlt0, hlt1, hlt2, ↓reduceIte]
        rw [hsteps, hiter, hshl3, hshl2, hshl1]
        exact ⟨by unfold ARITH_MIN_LEN; omega, rfl, by omega⟩

private theorem renormLen_step_lt (l : UInt32) (hl : 0 < l.toNat) (hlt : l.toNat < ARITH_MIN_LEN) :
    renormLen l hl =
      renormLen (l <<< (8 : UInt32)) (by have := uint32_shl8_toNat l hlt; omega) := by
  rw [renormLen]
  simp only [hlt, ↓reduceDIte]

private theorem renormLen_step_ge (l : UInt32) (hl : 0 < l.toNat) (hge : ¬ (l.toNat < ARITH_MIN_LEN)) :
    renormLen l hl = l := by
  rw [renormLen]
  simp only [hge, ↓reduceDIte]

/-- A4(c): The well-founded `renormLen` agrees with `renormIter 3` and reaches `≥ ARITH_MIN_LEN`. -/
theorem a4_renormLen_eq_iter3 (l : UInt32) (hl : 0 < l.toNat) :
    renormLen l hl = renormIter 3 l ∧ ARITH_MIN_LEN ≤ (renormLen l hl).toNat := by
  have hspec := a4_renorm_reaches_min_len l hl
  suffices hEq : renormLen l hl = renormIter 3 l by
    exact ⟨hEq, hEq ▸ hspec.1⟩
  by_cases h0 : l.toNat < ARITH_MIN_LEN
  · rw [renormLen_step_lt l hl h0]
    have hshl1 := uint32_shl8_toNat l h0
    by_cases h1 : (l <<< (8 : UInt32)).toNat < ARITH_MIN_LEN
    · rw [renormLen_step_lt _ _ h1]
      have hshl2 := uint32_shl8_toNat (l <<< (8 : UInt32)) h1
      by_cases h2 : (l <<< (8 : UInt32) <<< (8 : UInt32)).toNat < ARITH_MIN_LEN
      · rw [renormLen_step_lt _ _ h2]
        have hshl3 := uint32_shl8_toNat (l <<< (8 : UInt32) <<< (8 : UInt32)) h2
        have hnot3 : ¬ ((l <<< (8 : UInt32) <<< (8 : UInt32) <<< (8 : UInt32)).toNat < ARITH_MIN_LEN) := by
          unfold ARITH_MIN_LEN; omega
        rw [renormLen_step_ge _ _ hnot3]
        simp only [renormIter, h0, h1, h2, ↓reduceIte]
      · rw [renormLen_step_ge _ _ h2]
        simp only [renormIter, h0, h1, h2, ↓reduceIte]
    · rw [renormLen_step_ge _ _ h1]
      simp only [renormIter, h0, h1, ↓reduceIte]
  · rw [renormLen_step_ge l hl h0]
    simp only [renormIter, h0, ↓reduceIte]

/-- A4(d): Zero-length trap: `l = 0` is a fixed point of `l <<< 8` and never reaches `ARITH_MIN_LEN`. -/
theorem a4_zero_length_fixed_point :
    ((0 : UInt32) <<< (8 : UInt32)) = 0 ∧ (0 : UInt32).toNat < ARITH_MIN_LEN := by
  decide

/-! ## Theorem A5: `get_bits` Division Safety, `get_bit` Range & Non-Conformant Counterexamples -/

/-- A5(a): For `1 ≤ n ≤ 20` and `l.toNat ≥ 2^24`, `l >>> n` is strictly positive (`≥ 16`),
    proving `dec.value / (dec.length >>> n)` cannot divide by zero. -/
theorem a5_get_bits_div_nonzero (l : UInt32) (n : Nat)
    (hl : ARITH_MIN_LEN ≤ l.toNat) (hn_lo : 1 ≤ n) (hn_hi : n ≤ 20) :
    0 < (l >>> (UInt32.ofNat n)).toNat := by
  have hsh : (l >>> (UInt32.ofNat n)).toNat = l.toNat / 2 ^ n := by
    have hmod : (UInt32.ofNat n).toNat % 32 = n := by
      have : (UInt32.ofNat n).toNat = n := by
        simp
        omega
      omega
    rw [UInt32.toNat_shiftRight, hmod, Nat.shiftRight_eq_div_pow]
  rw [hsh]
  have hpow : 2 ^ n ≤ 2 ^ 20 := Nat.pow_le_pow_right (by omega) hn_hi
  have h20 : 2 ^ 20 = 1048576 := by decide
  unfold ARITH_MIN_LEN at hl
  have hpos : 0 < 2 ^ n := Nat.pow_pos (by omega)
  exact Nat.div_pos (by omega) hpos

/-- A5(b): On valid encoded streams satisfying `v.toNat < (l >>> n).toNat * 2^n`,
    `get_bits(n)` returns a value strictly `< 2^n`. -/
theorem a5_get_bits_valid_range (v l : UInt32) (n : Nat)
    (hl : ARITH_MIN_LEN ≤ l.toNat) (hn_lo : 1 ≤ n) (hn_hi : n ≤ 20)
    (hv : v.toNat < (l >>> (UInt32.ofNat n)).toNat * 2 ^ n) :
    (v / (l >>> (UInt32.ofNat n))).toNat < 2 ^ n := by
  have _hd_pos := a5_get_bits_div_nonzero l n hl hn_lo hn_hi
  rw [UInt32.toNat_div]
  exact Nat.div_lt_of_lt_mul hv

/-- `get_bit` return value (`XUASTC-LDR-Range-Coding.md` §Decode Single Bit). -/
def getBitResult (val len : UInt32) : UInt32 :=
  let half := len >>> (1 : UInt32)
  if val ≥ half then 1 else 0

/-- A5(c): `get_bit` unconditionally returns `0` or `1`, even on non-conformant streams. -/
theorem a5_get_bit_binary (val len : UInt32) :
    getBitResult val len = 0 ∨ getBitResult val len = 1 := by
  unfold getBitResult
  by_cases h : val ≥ len >>> (1 : UInt32) <;> simp [h]

/-- Residual `dec.value` after `get_bit` before renormalization
    (`XUASTC-LDR-Range-Coding.md` §Decode Single Bit). -/
def getBitNextVal (val len : UInt32) : UInt32 :=
  let half := len >>> (1 : UInt32)
  if val ≥ half then val - half else val

/-- A5(g): On valid encoded streams satisfying `v.toNat < 2 * (l >>> 1).toNat`,
    `get_bit` strictly preserves `value' < length'` before renormalization. -/
theorem a5_get_bit_valid_preserves_lt (v l : UInt32)
    (hv : v.toNat < 2 * (l >>> (1 : UInt32)).toNat) :
    (getBitNextVal v l).toNat < (l >>> (1 : UInt32)).toNat := by
  unfold getBitNextVal
  dsimp only
  by_cases h : v ≥ l >>> (1 : UInt32)
  · simp only [h, ↓reduceIte]
    have hge : (l >>> (1 : UInt32)).toNat ≤ v.toNat := h
    rw [UInt32.toNat_sub_of_le _ _ hge]
    omega
  · simp only [h, ↓reduceIte]
    have hlt : v.toNat < (l >>> (1 : UInt32)).toNat := Nat.lt_of_not_ge h
    exact hlt

/-- A5(h): Explicit odd-length non-conformant-stream boundary counterexample:
    at `l = 16,777,217` (odd `2k + 1`) and `v = 16,777,216` (`2k < l`),
    `get_bit` returns `1` and leaves `value' = 8,388,608 == length'`, violating `value' < length'`. -/
theorem a5_get_bit_odd_boundary_counterexample :
    let l : UInt32 := 16777217
    let v : UInt32 := 16777216
    ARITH_MIN_LEN ≤ l.toNat ∧ v.toNat < l.toNat ∧
    (l >>> (1 : UInt32)).toNat = 8388608 ∧
    getBitResult v l = 1 ∧
    (getBitNextVal v l).toNat = (l >>> (1 : UInt32)).toNat := by
  decide

/-- A5(i): For any normalized `l ≥ ARITH_MIN_LEN`, `get_bit` leaves `length' ≥ 8,388,608 > 0`
    (so `renorm` always terminates in at most 1 byte shift even on non-conformant streams). -/
theorem a5_get_bit_length_nonzero (l : UInt32) (hl : ARITH_MIN_LEN ≤ l.toNat) :
    8388608 ≤ (l >>> (1 : UInt32)).toNat := by
  have hsh : (l >>> (1 : UInt32)).toNat = l.toNat / 2 := by
    rw [UInt32.toNat_shiftRight]
    simp [Nat.shiftRight_eq_div_pow]
  unfold ARITH_MIN_LEN at hl
  omega

/-- A5(d): Explicit non-conformant-stream counterexample: `get_bits(1)` on `value = length = 0xFFFFFFFF`
    returns `2 ≥ 2^1` (demonstrating why `get_bits(1)` is NOT interchangeable with `get_bit()`). -/
theorem a5_corrupt_get_bits_1_overflow :
    ((0xFFFFFFFF : UInt32) / ((0xFFFFFFFF : UInt32) >>> (1 : UInt32))).toNat = 2 ∧
    2 ≥ 2 ^ 1 := by
  decide

/-- A5(e): Explicit non-conformant-stream counterexample: `get_bits(16)` on `value = length = 0xFFFFFFFF`
    returns `65537 ≥ 2^16`. -/
theorem a5_corrupt_get_bits_16_overflow :
    ((0xFFFFFFFF : UInt32) / ((0xFFFFFFFF : UInt32) >>> (16 : UInt32))).toNat = 65537 ∧
    65537 ≥ 2 ^ 16 := by
  decide

/-- A5(f): Explicit unrenormalized divide-by-zero counterexample: `0x00003FFF >>> 16 = 0`
    (and `(0xFFFFFFFF >>> 16) >>> 16 = 0`), proving why returning early before `renorm`
    without short-circuiting on a latched error causes integer divide-by-zero. -/
theorem a5_unrenormalized_div_zero_hazard :
    ((0x00003FFF : UInt32) >>> (16 : UInt32)) = 0 ∧
    (((0xFFFFFFFF : UInt32) >>> (16 : UInt32)) >>> (16 : UInt32)) = 0 := by
  decide

/-! ## Theorem A6: Binary Model `update_binary_model` Invariants -/

/-- Rescaled counts `(bit0_count', bit_count')` in `update_binary_model`
    (`XUASTC-LDR-Range-Coding.md` §Binary Model). -/
def updateBinaryCounts (b0 b : Nat) : Nat × Nat :=
  if b ≥ BM_MAX_COUNT then
    if (b0 + 1) / 2 = (b + 1) / 2 then ((b0 + 1) / 2, (b + 1) / 2 + 1)
    else ((b0 + 1) / 2, (b + 1) / 2)
  else
    (b0, b)

/-- Recomputed probability snapshot `bit0_prob = (b0' * (2^31 / b'')) >> 18`. -/
def computeBit0Prob (b0' b'' : Nat) : Nat :=
  let scale := 2147483648 / b''
  (b0' * scale) / 262144

/-- A6(a): `update_binary_model` preserves `1 ≤ b0' < b'' < 8192` for all pre-update counts
    `1 ≤ b0 < b ≤ 16380` (which subsumes all reachable states `b ≤ 8191 + 128 = 8319`). -/
theorem a6_update_binary_counts_invariant (b0 b : Nat)
    (hb0 : 1 ≤ b0) (hlt : b0 < b) (hb_hi : b ≤ 16380) :
    let (b0', b'') := updateBinaryCounts b0 b
    1 ≤ b0' ∧ b0' < b'' ∧ b'' < BM_MAX_COUNT := by
  unfold updateBinaryCounts BM_MAX_COUNT
  by_cases h : b ≥ 8192
  · simp only [h, ↓reduceIte]
    by_cases heq : (b0 + 1) / 2 = (b + 1) / 2
    · simp only [heq, ↓reduceIte]; omega
    · simp only [heq, ↓reduceIte]; omega
  · simp only [h, ↓reduceIte]; omega

/-- A6(b): Given `1 ≤ b0' < b'' < 8192`, the probability scale and `bit0_prob` satisfy
    no 32-bit overflow (`b0' * scale < 2^31`) and strict bounds `0 < bit0_prob < 8192`. -/
theorem a6_update_binary_prob_bounds (b0' b'' : Nat)
    (hb0' : 1 ≤ b0') (hlt : b0' < b'') (hb'' : b'' < BM_MAX_COUNT) :
    let scale := 2147483648 / b''
    b0' * scale < 2147483648 ∧
    0 < computeBit0Prob b0' b'' ∧
    computeBit0Prob b0' b'' < BM_MAX_COUNT := by
  unfold computeBit0Prob BM_MAX_COUNT at *
  dsimp only
  have hscale_ge : 262144 < 2147483648 / b'' := by
    have h1 : 262145 * b'' ≤ 2147483648 := by omega
    have h2 : 262145 ≤ 2147483648 / b'' := (Nat.le_div_iff_mul_le (by omega)).2 h1
    omega
  have hmul_le : b'' * (2147483648 / b'') ≤ 2147483648 := Nat.mul_div_le 2147483648 b''
  have hb0_mul_le : b0' * (2147483648 / b'') + (2147483648 / b'') ≤ b'' * (2147483648 / b'') := by
    have : (b0' + 1) * (2147483648 / b'') ≤ b'' * (2147483648 / b'') :=
      Nat.mul_le_mul_right (2147483648 / b'') hlt
    rw [Nat.add_mul, Nat.one_mul] at this
    exact this
  have hmul_lt : b0' * (2147483648 / b'') < 2147483648 := by omega
  have hmul_ge : 262144 < b0' * (2147483648 / b'') := by
    have : 1 * (2147483648 / b'') ≤ b0' * (2147483648 / b'') :=
      Nat.mul_le_mul_right (2147483648 / b'') hb0'
    omega
  refine ⟨hmul_lt, ?_, ?_⟩
  · omega
  · omega

/-- A6(c): Combined end-to-end invariant for `update_binary_model`. -/
theorem a6_update_binary_model_full (b0 b : Nat)
    (hb0 : 1 ≤ b0) (hlt : b0 < b) (hb_hi : b ≤ 16380) :
    let (b0', b'') := updateBinaryCounts b0 b
    1 ≤ b0' ∧ b0' < b'' ∧ b'' < BM_MAX_COUNT ∧
    0 < computeBit0Prob b0' b'' ∧ computeBit0Prob b0' b'' < BM_MAX_COUNT := by
  have ⟨h1, h2, h3⟩ := a6_update_binary_counts_invariant b0 b hb0 hlt hb_hi
  have ⟨_, h4, h5⟩ := a6_update_binary_prob_bounds (updateBinaryCounts b0 b).1
    (updateBinaryCounts b0 b).2 h1 h2 h3
  exact ⟨h1, h2, h3, h4, h5⟩

/-- A6(d): Witness showing why the `if bit0_count == bit_count: bit_count += 1` fixup is
    necessary: at `(b0, b) = (8191, 8192)`, naive halving collides at `4096 == 4096`. -/
theorem a6_fixup_necessity_witness :
    (8191 + 1) / 2 = (8192 + 1) / 2 ∧
    updateBinaryCounts 8191 8192 = (4096, 4097) := by
  decide

/-! ## Theorem A7: Multi-Symbol Model `update_multi_model` Invariants -/

/-- One halving pass of `update_multi_model` (`XUASTC-LDR-Range-Coding.md` §Multi-Symbol Model). -/
def halveFreqs (freqs : List Nat) : List Nat :=
  freqs.map (fun f => (f + 1) / 2)

/-- A7(a): Halving preserves alphabet length. -/
theorem a7_halve_length (freqs : List Nat) : (halveFreqs freqs).length = freqs.length := by
  simp [halveFreqs]

/-- A7(b): Halving preserves strict positivity `f ≥ 1` of every symbol frequency. -/
theorem a7_halve_pos (freqs : List Nat) (hpos : ∀ f ∈ freqs, 1 ≤ f) :
    ∀ f ∈ halveFreqs freqs, 1 ≤ f := by
  intro f hf
  simp only [halveFreqs, List.mem_map] at hf
  rcases hf with ⟨x, hx, rfl⟩
  have := hpos x hx
  omega

/-- Key linear bound: `2 * (halveFreqs freqs).sum ≤ freqs.sum + freqs.length`. -/
private theorem halve_sum_double_le (freqs : List Nat) :
    2 * (halveFreqs freqs).sum ≤ freqs.sum + freqs.length := by
  induction freqs with
  | nil => simp [halveFreqs]
  | cons x xs ih =>
    simp only [halveFreqs, List.map_cons, List.sum_cons, List.length_cons] at ih ⊢
    omega

/-- Sum of positive list entries is at least its length. -/
private theorem sum_ge_length (freqs : List Nat) (hpos : ∀ f ∈ freqs, 1 ≤ f) :
    freqs.length ≤ freqs.sum := by
  induction freqs with
  | nil => simp
  | cons x xs ih =>
    simp only [List.sum_cons, List.length_cons]
    have hx : 1 ≤ x := hpos x (by simp)
    have hxs : xs.length ≤ xs.sum := ih (fun f hf => hpos f (by simp [hf]))
    omega

/-- A7(c): Whenever `freqs.length ≤ 2048` and `freqs.sum ≥ 32768`, one halving pass
    strictly decreases `total_sym_freq`. -/
theorem a7_halve_sum_strictly_decreases (freqs : List Nat)
    (hlen : freqs.length ≤ ARITH_MAX_SYMS) (hge : DM_MAX_COUNT ≤ freqs.sum) :
    (halveFreqs freqs).sum < freqs.sum := by
  have h2 := halve_sum_double_le freqs
  unfold ARITH_MAX_SYMS DM_MAX_COUNT at *
  omega

/-- Terminating halving `while total_sym_freq >= DM_MAX_COUNT` loop in `update_multi_model`. -/
def halveLoop (freqs : List Nat) (hlen : freqs.length ≤ ARITH_MAX_SYMS) : List Nat :=
  if hge : DM_MAX_COUNT ≤ freqs.sum then
    halveLoop (halveFreqs freqs) (by rw [a7_halve_length]; exact hlen)
  else
    freqs
termination_by freqs.sum
decreasing_by
  exact a7_halve_sum_strictly_decreases freqs hlen hge

/-- A7(d): `halveLoop` terminates and preserves length, `f_i ≥ 1`, and yields
    `freqs.length ≤ total' < 32768`. -/
theorem a7_halveLoop_postcondition (freqs : List Nat)
    (hlen : freqs.length ≤ ARITH_MAX_SYMS) (hpos : ∀ f ∈ freqs, 1 ≤ f) :
    let freqs' := halveLoop freqs hlen
    freqs'.length = freqs.length ∧
    (∀ f ∈ freqs', 1 ≤ f) ∧
    freqs.length ≤ freqs'.sum ∧
    freqs'.sum < DM_MAX_COUNT := by
  suffices h : ∀ s (fs : List Nat) (hl : fs.length ≤ ARITH_MAX_SYMS),
      fs.sum = s → (∀ f ∈ fs, 1 ≤ f) →
      (halveLoop fs hl).length = fs.length ∧
      (∀ f ∈ halveLoop fs hl, 1 ≤ f) ∧
      fs.length ≤ (halveLoop fs hl).sum ∧
      (halveLoop fs hl).sum < DM_MAX_COUNT by
    exact h freqs.sum freqs hlen rfl hpos
  intro s
  refine Nat.strongRecOn s ?_
  intro s ih fs hl hsum hp
  unfold halveLoop
  split
  · next hge =>
    have hlt : (halveFreqs fs).sum < s := by
      rw [← hsum]
      exact a7_halve_sum_strictly_decreases fs hl hge
    have hl' : (halveFreqs fs).length ≤ ARITH_MAX_SYMS := by
      rw [a7_halve_length]; exact hl
    have hp' := a7_halve_pos fs hp
    have ⟨h1, h2, h3, h4⟩ := ih (halveFreqs fs).sum hlt (halveFreqs fs) hl' rfl hp'
    rw [a7_halve_length] at h1 h3
    exact ⟨h1, h2, h3, h4⟩
  · next hlt =>
    have hlo := sum_ge_length fs hp
    exact ⟨rfl, hp, hlo, by omega⟩

/-- Cumulative frequency entry `cum_sym_freqs[i] = (scale * prefixSum(i)) >> 16` for `i < n`,
    and `DM_MAX_COUNT` for `i = n`. -/
def cumSymFreq (freqs : List Nat) (i : Nat) : Nat :=
  if i < freqs.length then
    let scale := 2147483648 / freqs.sum
    (scale * (freqs.take i).sum) / 65536
  else
    DM_MAX_COUNT

/-- A7(e): For `0 < total < 32768`, `scale = 2^31 / total` satisfies `scale ≥ 2^16`
    (in fact `scale ≥ 65538`), so `scale * f ≥ 2^16` for every `f ≥ 1`. -/
theorem a7_scale_mul_ge_65536 (total f : Nat)
    (ht_pos : 0 < total) (ht_lt : total < DM_MAX_COUNT) (hf : 1 ≤ f) :
    65536 ≤ (2147483648 / total) * f := by
  unfold DM_MAX_COUNT at ht_lt
  have h1 : 65536 * total ≤ 2147483648 := by omega
  have hscale : 65536 ≤ 2147483648 / total := (Nat.le_div_iff_mul_le ht_pos).2 h1
  have hmul : (2147483648 / total) * 1 ≤ (2147483648 / total) * f :=
    Nat.mul_le_mul_left _ hf
  omega

private theorem take_succ_sum (freqs : List Nat) (i : Nat) (hi : i < freqs.length) :
    (freqs.take (i + 1)).sum = (freqs.take i).sum + freqs[i] := by
  induction freqs generalizing i with
  | nil => simp at hi
  | cons x xs ih =>
    cases i with
    | zero => simp
    | succ k =>
      simp only [List.take_succ_cons, List.sum_cons, List.getElem_cons_succ]
      have hk : k < xs.length := by simpa using hi
      rw [ih k hk]
      omega

private theorem take_sum_add_drop_sum (freqs : List Nat) (i : Nat) :
    (freqs.take i).sum + (freqs.drop i).sum = freqs.sum := by
  rw [← List.sum_append, List.take_append_drop]

private theorem take_sum_lt_sum (freqs : List Nat) (i : Nat)
    (hi : i < freqs.length) (hpos : ∀ f ∈ freqs, 1 ≤ f) :
    (freqs.take i).sum + 1 ≤ freqs.sum := by
  have hsplit := take_sum_add_drop_sum freqs i
  have hdrop_ne : freqs.drop i ≠ [] := by
    intro hempty
    have hlen := congrArg List.length hempty
    simp at hlen
    omega
  cases hd : freqs.drop i with
  | nil => exact absurd hd hdrop_ne
  | cons y ys =>
    have hy_mem : y ∈ freqs := by
      have : y ∈ freqs.drop i := by rw [hd]; simp
      exact List.mem_of_mem_drop this
    have hy : 1 ≤ y := hpos y hy_mem
    rw [hd, List.sum_cons] at hsplit
    omega

/-- A7(f): `cum_sym_freqs` is strictly increasing across the entire table `0 ≤ i < n`:
    `cumSymFreq freqs 0 = 0`, `cumSymFreq freqs i < cumSymFreq freqs (i + 1)`, and
    `cumSymFreq freqs n = 32768`. -/
theorem a7_cum_sym_freqs_strictly_increasing (freqs : List Nat)
    (hpos : ∀ f ∈ freqs, 1 ≤ f) (ht_lt : freqs.sum < DM_MAX_COUNT)
    (i : Nat) (hi : i < freqs.length) :
    cumSymFreq freqs 0 = 0 ∧
    cumSymFreq freqs i < cumSymFreq freqs (i + 1) ∧
    cumSymFreq freqs freqs.length = DM_MAX_COUNT := by
  have ht_pos : 0 < freqs.sum := by
    have := sum_ge_length freqs hpos
    omega
  refine ⟨?_, ?_, ?_⟩
  · unfold cumSymFreq
    have h0 : 0 < freqs.length := by omega
    simp [h0]
  · unfold cumSymFreq
    simp only [hi, ↓reduceIte]
    by_cases hi1 : i + 1 < freqs.length
    · simp only [hi1, ↓reduceIte]
      rw [take_succ_sum freqs i hi, Nat.mul_add]
      have hfi : 1 ≤ freqs[i] := hpos freqs[i] (List.getElem_mem hi)
      have hge := a7_scale_mul_ge_65536 freqs.sum freqs[i] ht_pos ht_lt hfi
      omega
    · simp only [hi1, ↓reduceIte]
      have hsum_le : (freqs.take i).sum + 1 ≤ freqs.sum := take_sum_lt_sum freqs i hi hpos
      have hmul_le : freqs.sum * (2147483648 / freqs.sum) ≤ 2147483648 :=
        Nat.mul_div_le 2147483648 freqs.sum
      have hstep : ((freqs.take i).sum + 1) * (2147483648 / freqs.sum) ≤
          freqs.sum * (2147483648 / freqs.sum) :=
        Nat.mul_le_mul_right (2147483648 / freqs.sum) hsum_le
      have hscale_ge := a7_scale_mul_ge_65536 freqs.sum 1 ht_pos ht_lt (by omega)
      rw [Nat.add_mul, Nat.one_mul, Nat.mul_comm (freqs.take i).sum] at hstep
      unfold DM_MAX_COUNT
      omega
  · unfold cumSymFreq
    simp

end XuastcProofs.RangeCoder
