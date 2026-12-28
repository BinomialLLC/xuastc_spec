/-!
# XUASTC LDR Bitstream & Zstd Framing Invariants (Theorems A10 & A11)

Formal verification of:
- **A10** (`spec/XUASTC-LDR-Specification.md` §Block Decoding / Command Decoding Rules / RUN Command):
  Full-Zstd `mode_byte : BitVec 8` 4-command disjoint exhaustive partition covering all 256 byte
  values (`RAW`, `RUN`, `SOLID`, `REUSE`), `RUN` length bounds `1 ≤ 1 + (b >>> 2) ≤ 64`, and
  `REUSE` index bounds `0..2`.
- **A11** (`spec/XUASTC-LDR-Specification.md` §Zstd Side Section Content Sizes and Size Bound):
  RFC 8878 §3.1.1.1 Zstd `Window_Size ≤ 2^27 ↔ wd ≤ 136` (both with `windowLog ≤ 27` and
  unconditionally for all `wd < 256`, with explicit `wd = 137` / `wd = 143` pitfall witnesses),
  `Frame_Content_Size` range non-overlap (`0..255` vs `256..65791`) & `fcs_offset` bounds
  (`5..10`, and `5..6` with total header `≤ 14` bytes when `dict_id_len = 0`), and worst-case
  per-block Zstd budget (`442 * 2 = 884 ≤ 1024`) & Hybrid budget (`275 * 2 = 550 ≤ 576`).
-/

namespace XuastcProofs.Bitstream

/-! ## Theorem A10: Full-Zstd `mode_byte` 4-Command Disjoint Partition & `RUN` Length -/

/-- Full-Zstd command kinds (`XUASTC-LDR-Specification.md` §Command Decoding Rules). -/
inductive ModeCmd where
  | raw
  | run
  | solid
  | reuse
  deriving DecidableEq, Repr

/-- `(mode_byte & 3) == 1` → `RUN`. -/
def isRun (b : BitVec 8) : Bool := (b &&& 3#8) == 1#8

/-- `(mode_byte & 15) == 0b0011` → `SOLID`. -/
def isSolid (b : BitVec 8) : Bool := (b &&& 15#8) == 3#8

/-- `(mode_byte & 1) == 0` → `RAW`. -/
def isRaw (b : BitVec 8) : Bool := (b &&& 1#8) == 0#8

/-- `(mode_byte & 15) ∈ {0b0111, 0b1011, 0b1111}` → `REUSE`. -/
def isReuse (b : BitVec 8) : Bool :=
  let lo := b &&& 15#8
  lo == 7#8 || lo == 11#8 || lo == 15#8

/-- Total classifier mapping every `mode_byte : BitVec 8` to its unique command. -/
def classifyModeByte (b : BitVec 8) : ModeCmd :=
  if isRaw b then .raw
  else if isRun b then .run
  else if isSolid b then .solid
  else .reuse

/-- Count of predicates satisfied by `b` (always `1`). -/
def matchedCmdCount (b : BitVec 8) : Nat :=
  (if isRaw b then 1 else 0) +
  (if isRun b then 1 else 0) +
  (if isSolid b then 1 else 0) +
  (if isReuse b then 1 else 0)

/-- `RUN` length formula `run_len = 1 + (mode_byte >> 2)` (`XUASTC-LDR-Specification.md` §RUN Command). -/
def runLen (b : BitVec 8) : Nat := 1 + (b >>> 2).toNat

/-- A10(a): The 4 command patterns form an exact partition of all 256 `mode_byte` values:
    every byte matches at least one and at most one pattern (`matchedCmdCount b = 1`). -/
theorem a10_mode_byte_exact_partition :
    ∀ b : BitVec 8, matchedCmdCount b = 1 := by
  decide

/-- A10(b): Exhaustiveness: every `b : BitVec 8` matches at least one of the 4 commands. -/
theorem a10_mode_byte_exhaustive :
    ∀ b : BitVec 8, isRun b = true ∨ isSolid b = true ∨ isRaw b = true ∨ isReuse b = true := by
  decide

/-- A10(c): Pairwise disjointness across all 6 command pairs. -/
theorem a10_mode_byte_pairwise_disjoint :
    ∀ b : BitVec 8,
      ¬(isRun b = true ∧ isSolid b = true) ∧
      ¬(isRun b = true ∧ isRaw b = true) ∧
      ¬(isRun b = true ∧ isReuse b = true) ∧
      ¬(isSolid b = true ∧ isRaw b = true) ∧
      ¬(isSolid b = true ∧ isReuse b = true) ∧
      ¬(isRaw b = true ∧ isReuse b = true) := by
  decide

/-- A10(d): `classifyModeByte` agrees with every predicate. -/
theorem a10_classify_iff :
    ∀ b : BitVec 8,
      (classifyModeByte b = .raw ↔ isRaw b = true) ∧
      (classifyModeByte b = .run ↔ isRun b = true) ∧
      (classifyModeByte b = .solid ↔ isSolid b = true) ∧
      (classifyModeByte b = .reuse ↔ isReuse b = true) := by
  decide

/-- A10(e): `RUN` length satisfies `1 ≤ 1 + (b >>> 2) ≤ 64` for all `b : BitVec 8`. -/
theorem a10_run_len_bounds (b : BitVec 8) :
    1 ≤ runLen b ∧ runLen b ≤ 64 := by
  unfold runLen
  have hlt : b.toNat < 256 := b.isLt
  have hsh : (b >>> 2).toNat = b.toNat / 4 := by
    simp [BitVec.toNat_ushiftRight, Nat.shiftRight_eq_div_pow]
  omega

/-- A10(f): Every valid `len ∈ [1, 64]` is realized by a `RUN` mode byte. -/
theorem a10_run_len_surjective (len : Nat) (hlo : 1 ≤ len) (hhi : len ≤ 64) :
    let b : BitVec 8 := BitVec.ofNat 8 (((len - 1) * 4) + 1)
    isRun b = true ∧ runLen b = len := by
  dsimp only
  unfold isRun runLen
  have hlt256 : (len - 1) * 4 + 1 < 256 := by omega
  constructor
  · apply beq_iff_eq.mpr
    apply BitVec.eq_of_toNat_eq
    simp only [BitVec.toNat_and, BitVec.toNat_ofNat, Nat.reducePow]
    rw [Nat.mod_eq_of_lt hlt256]
    have hmod : (((len - 1) * 4 + 1) &&& 3) = (((len - 1) * 4 + 1) % 4) :=
      Nat.and_two_pow_sub_one_eq_mod _ 2
    rw [hmod]
    omega
  · simp only [BitVec.toNat_ushiftRight, BitVec.toNat_ofNat, Nat.reducePow,
      Nat.shiftRight_eq_div_pow]
    rw [Nat.mod_eq_of_lt hlt256]
    omega

/-- A10(g): Every `REUSE` byte has `((b >>> 2) &&& 3) ∈ {1, 2, 3}`, so `reuse_index ∈ {0, 1, 2}`
    with no underflow. -/
theorem a10_reuse_index_bounds :
    ∀ b : BitVec 8, isReuse b = true →
      1 ≤ ((b >>> 2) &&& 3#8).toNat ∧ ((b >>> 2) &&& 3#8).toNat ≤ 3 := by
  decide

/-! ## Theorem A11: RFC 8878 Zstd Window Size, FCS Bounds, and Worst-Case Budgets -/

/-- RFC 8878 §3.1.1.1.2 `windowLog = 10 + (Window_Descriptor >> 3)`. -/
def zstdWindowLog (wd : Nat) : Nat := 10 + wd / 8

/-- RFC 8878 §3.1.1.1.2 `windowBase = 1 << windowLog`. -/
def zstdWindowBase (wd : Nat) : Nat := 2 ^ (zstdWindowLog wd)

/-- RFC 8878 §3.1.1.1.2 `Window_Size = windowBase + (windowBase >> 3) * (wd & 7)`. -/
def zstdWindowSize (wd : Nat) : Nat :=
  let base := zstdWindowBase wd
  base + (base / 8) * (wd % 8)

/-- Maximum allowed Zstd window size: `128 MiB = 2^27 = 134217728`. -/
def ZSTD_MAX_WINDOW_SIZE : Nat := 2 ^ 27

/-- A11(a): When `windowLog wd ≤ 27`, `Window_Size ≤ 2^27 ↔ wd ≤ 136`. -/
theorem a11_zstd_window_size_iff_wl27 (wd : Nat) (hwl : zstdWindowLog wd ≤ 27) :
    zstdWindowSize wd ≤ ZSTD_MAX_WINDOW_SIZE ↔ wd ≤ 136 := by
  unfold zstdWindowSize zstdWindowBase zstdWindowLog ZSTD_MAX_WINDOW_SIZE at *
  dsimp only
  constructor
  · intro hle
    by_cases h136 : wd ≤ 136
    · exact h136
    · have hdiv : wd / 8 = 17 := by omega
      have hmod : 1 ≤ wd % 8 := by omega
      rw [hdiv] at hle
      have h27 : 2 ^ (10 + 17) = 134217728 := by decide
      have hdiv8 : 134217728 / 8 = 16777216 := by decide
      rw [h27, hdiv8] at hle
      omega
  · intro hle
    by_cases h136 : wd = 136
    · subst h136; decide
    · have hpow : 2 ^ (10 + wd / 8) ≤ 2 ^ 26 := Nat.pow_le_pow_right (by omega) (by omega)
      have h26 : 2 ^ 26 = 67108864 := by decide
      have h27 : 2 ^ 27 = 134217728 := by decide
      have hmod : wd % 8 ≤ 7 := by omega
      have hmul : (2 ^ (10 + wd / 8) / 8) * (wd % 8) ≤ (67108864 / 8) * 7 :=
        Nat.mul_le_mul (Nat.div_le_div_right (by omega)) hmod
      omega

/-- A11(b): Unconditionally for all `wd : Nat`, `Window_Size ≤ 2^27 ↔ wd ≤ 136`. -/
theorem a11_zstd_window_size_iff (wd : Nat) :
    zstdWindowSize wd ≤ ZSTD_MAX_WINDOW_SIZE ↔ wd ≤ 136 := by
  by_cases hwl : zstdWindowLog wd ≤ 27
  · exact a11_zstd_window_size_iff_wl27 wd hwl
  · constructor
    · intro hle
      have hge28 : 28 ≤ zstdWindowLog wd := by omega
      have hpow : 2 ^ 28 ≤ zstdWindowBase wd := Nat.pow_le_pow_right (by omega) hge28
      unfold zstdWindowSize ZSTD_MAX_WINDOW_SIZE at hle
      dsimp only at hle
      have : 2 ^ 27 < 2 ^ 28 := by decide
      omega
    · intro hle
      unfold zstdWindowLog at hwl
      omega

/-- A11(c): Explicit witnesses for the spec's `windowLog == 27` pitfall:
    `wd = 137` (`144 MiB`) and `wd = 143` (`240 MiB`) both satisfy `windowLog = 27 ≤ 27`
    yet exceed `128 MiB = 2^27`. -/
theorem a11_zstd_window_log27_pitfall :
    zstdWindowLog 137 = 27 ∧ zstdWindowSize 137 = 150994944 ∧ zstdWindowSize 137 > ZSTD_MAX_WINDOW_SIZE ∧
    zstdWindowLog 143 = 27 ∧ zstdWindowSize 143 = 251658240 ∧ zstdWindowSize 143 > ZSTD_MAX_WINDOW_SIZE := by
  decide

/-- RFC 8878 §3.1.1.1.1 `Dict_ID_Flag → dict_id_len` (`0/1/2/3 ↦ 0/1/2/4`). -/
def zstdDictIdLen (fhd : BitVec 8) : Nat :=
  match (fhd &&& 3#8).toNat with
  | 0 => 0
  | 1 => 1
  | 2 => 2
  | _ => 4

/-- RFC 8878 §3.1.1.1 `Single_Segment_Flag = FHD[5]`. -/
def zstdSingleSeg (fhd : BitVec 8) : Bool :=
  ((fhd >>> 5) &&& 1#8) == 1#8

/-- RFC 8878 §3.1.1.1 `FCS_Flag = FHD[7:6]`. -/
def zstdFcsFlag (fhd : BitVec 8) : Nat :=
  (fhd >>> 6).toNat

/-- RFC 8878 §3.1.1.1 `fcs_offset = 5 + (Single_Segment_Flag ? 0 : 1) + dict_id_len`. -/
def zstdFcsOffset (fhd : BitVec 8) : Nat :=
  5 + (if zstdSingleSeg fhd then 0 else 1) + zstdDictIdLen fhd

/-- RFC 8878 §3.1.1.1 `Frame_Content_Size` field width in bytes (`0` = unknown, must reject). -/
def zstdFcsWidth (fhd : BitVec 8) : Nat :=
  match zstdFcsFlag fhd, zstdSingleSeg fhd with
  | 0, false => 0
  | 0, true  => 1
  | 1, _     => 2
  | 2, _     => 4
  | _, _     => 8

/-- A11(d): `fcs_offset` bounds across all 256 `Frame_Header_Descriptor` byte values:
    general `5 ≤ fcs_offset ≤ 10`, total frame header `≤ 18` bytes; and for XUASTC LDR
    (`Dict_ID_Flag = 0`), `fcs_offset ∈ {5, 6}` and total frame header `≤ 14` bytes. -/
theorem a11_zstd_fcs_offset_bounds :
    ∀ fhd : BitVec 8,
      5 ≤ zstdFcsOffset fhd ∧
      zstdFcsOffset fhd ≤ 10 ∧
      zstdFcsOffset fhd + zstdFcsWidth fhd ≤ 18 ∧
      (zstdDictIdLen fhd = 0 →
        (zstdFcsOffset fhd = 5 ∨ zstdFcsOffset fhd = 6) ∧
        zstdFcsOffset fhd + zstdFcsWidth fhd ≤ 14) := by
  decide

/-- A11(e): FCS unknown-size rejection condition: `fcs_width = 0 ↔ FCS_Flag = 0 ∧ ¬Single_Segment_Flag`. -/
theorem a11_zstd_fcs_unknown_iff :
    ∀ fhd : BitVec 8, zstdFcsWidth fhd = 0 ↔ zstdFcsFlag fhd = 0 ∧ zstdSingleSeg fhd = false := by
  decide

/-- A11(f): RFC 8878 1-byte (`0..255`) and 2-byte (`u16 + 256 ∈ 256..65791`) FCS ranges are
    strictly disjoint and contiguously cover `[0, 65791]`. -/
theorem a11_zstd_fcs_1byte_2byte_non_overlap (a b : Nat) (ha : a < 256) (hb : b < 65536) :
    a < b + 256 ∧ b + 256 ≤ 65791 := by
  omega

/-- Full Zstd per-block worst-case decompressed stream sum (`XUASTC-LDR-Specification.md`). -/
def fullZstdWorstCasePerBlock : Nat :=
  1 + 4 + 1 + 1 + (16 + 16) + (4 * 32) + 1 + 2 + 64 + 64 + 16 + 32 + 32 + 64

/-- Hybrid per-block worst-case decompressed stream sum (`XUASTC-LDR-Specification.md`). -/
def hybridWorstCasePerBlock : Nat :=
  1 + 2 + 64 + 64 + 16 + 32 + 32 + 64

/-- A11(g): Worst-case per-block Zstd (`442 * 2 ≤ 1024`) and Hybrid (`275 * 2 ≤ 576`) budgets,
    with spare margin exceeding max per-stripe trailing partial bytes (`7` and `4` respectively). -/
theorem a11_zstd_and_hybrid_budgets :
    fullZstdWorstCasePerBlock = 442 ∧
    fullZstdWorstCasePerBlock * 2 ≤ 1024 ∧
    1024 - fullZstdWorstCasePerBlock * 2 ≥ 7 ∧
    hybridWorstCasePerBlock = 275 ∧
    hybridWorstCasePerBlock * 2 ≤ 576 ∧
    576 - hybridWorstCasePerBlock * 2 ≥ 4 := by
  decide

end XuastcProofs.Bitstream
