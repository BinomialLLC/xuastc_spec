/-!
# XUASTC LDR Stripes & KTX2 Container Invariants (Theorems A14, A15, A16, A19)

Formal verification of:
- **A14** (`spec/XUASTC-LDR-Stripes.md` §Syntax 5, *Offset table*):
  Canonical unsigned LEB128 varint (`1 ≤ len ≤ 5`) is a bijection onto `0..2^32-1`
  (both injective and surjective), rejecting non-minimal encodings like `[0x80, 0x00]`,
  over-long encodings (`len > 5`), and values `> UINT32_MAX` (`[0x80, 0x80, 0x80, 0x80, 0x10]`).
- **A15** (`spec/XUASTC-LDR-Stripes.md` §Syntax 4 & §Syntax 5, *Exact consumption*):
  Exact stripe sub-span consumption equivalence for `vpb ∈ {1, 2, 4, 8}` between the closed-form
  check `((codes_read + vpb - 1) / vpb) == span_len`, the no-over-read / last-byte-touched
  specification, and an operational byte-fetching bit-reader cursor.
- **A16** (`spec/XUASTC-LDR-Stripes.md` §The Seam Rule):
  Stripe seam rule `R = 4 / Nat.gcd bh 4` yields `4 ∣ (k * R * bh)` for every `bh, k` and is
  minimal (`4 ∣ (m * bh) ↔ R ∣ m`), plus exact table verification on `{4, 5, 6, 8, 10, 12}`.
- **A19** (`spec/XUASTC-LDR-Container-and-KTX2.md` §Normative Container and Validation Limits & §Key/Value Data):
  64-bit overflow-free bounds `(ofs ≤ fl ∧ len ≤ fl - ofs) ↔ ofs.toNat + len.toNat ≤ fl.toNat`
  (plus wrapping counterexample for naive `ofs + len ≤ fl`), mip `levelCount ≤ 15 < 32` for
  `1 ≤ w, h ≤ 16384`, and 4-byte KVD value-padding alignment `(4 - (kvl & 3)) & 3`.
-/

namespace XuastcProofs.Container

/-! ## Theorem A14: Canonical LEB128 Varint Bijection (`len ≤ 5`) -/

/-- Canonical unsigned LEB128 encoder for `v : UInt32` (`1..5` bytes). -/
def encodeCanonLeb128 (v : UInt32) : List UInt8 :=
  let n := v.toNat
  if n < 128 then
    [UInt8.ofNat n]
  else if n < 16384 then
    [UInt8.ofNat (n % 128 + 128), UInt8.ofNat (n / 128)]
  else if n < 2097152 then
    [UInt8.ofNat (n % 128 + 128),
     UInt8.ofNat ((n / 128) % 128 + 128),
     UInt8.ofNat (n / 16384)]
  else if n < 268435456 then
    [UInt8.ofNat (n % 128 + 128),
     UInt8.ofNat ((n / 128) % 128 + 128),
     UInt8.ofNat ((n / 16384) % 128 + 128),
     UInt8.ofNat (n / 2097152)]
  else
    [UInt8.ofNat (n % 128 + 128),
     UInt8.ofNat ((n / 128) % 128 + 128),
     UInt8.ofNat ((n / 16384) % 128 + 128),
     UInt8.ofNat ((n / 2097152) % 128 + 128),
     UInt8.ofNat (n / 268435456)]

/-- Canonical unsigned LEB128 decoder enforcing:
    - length `1..5`,
    - continuation bit `0x80` set on all non-final bytes and clear on the final byte,
    - minimal encoding (final byte `> 0` whenever `len ≥ 2`),
    - 32-bit range (final byte `≤ 15` when `len = 5`). -/
def decodeCanonLeb128 : List UInt8 → Option UInt32
  | [b0] =>
    if b0.toNat < 128 then some (UInt32.ofNat b0.toNat) else none
  | [b0, b1] =>
    if 128 ≤ b0.toNat ∧ 1 ≤ b1.toNat ∧ b1.toNat < 128 then
      some (UInt32.ofNat ((b0.toNat - 128) + b1.toNat * 128))
    else none
  | [b0, b1, b2] =>
    if 128 ≤ b0.toNat ∧ 128 ≤ b1.toNat ∧ 1 ≤ b2.toNat ∧ b2.toNat < 128 then
      some (UInt32.ofNat ((b0.toNat - 128) + (b1.toNat - 128) * 128 + b2.toNat * 16384))
    else none
  | [b0, b1, b2, b3] =>
    if 128 ≤ b0.toNat ∧ 128 ≤ b1.toNat ∧ 128 ≤ b2.toNat ∧ 1 ≤ b3.toNat ∧ b3.toNat < 128 then
      some (UInt32.ofNat ((b0.toNat - 128) + (b1.toNat - 128) * 128 +
        (b2.toNat - 128) * 16384 + b3.toNat * 2097152))
    else none
  | [b0, b1, b2, b3, b4] =>
    if 128 ≤ b0.toNat ∧ 128 ≤ b1.toNat ∧ 128 ≤ b2.toNat ∧ 128 ≤ b3.toNat ∧
       1 ≤ b4.toNat ∧ b4.toNat ≤ 15 then
      some (UInt32.ofNat ((b0.toNat - 128) + (b1.toNat - 128) * 128 +
        (b2.toNat - 128) * 16384 + (b3.toNat - 128) * 2097152 + b4.toNat * 268435456))
    else none
  | _ => none

/-- A14(a): Every encoded canonical LEB128 varint has length in `[1, 5]`. -/
theorem a14_encode_len_bounds (v : UInt32) :
    1 ≤ (encodeCanonLeb128 v).length ∧ (encodeCanonLeb128 v).length ≤ 5 := by
  unfold encodeCanonLeb128
  dsimp only
  split
  · simp
  · split
    · simp
    · split
      · simp
      · split <;> simp

private theorem uint8_ofNat_toNat_lt (n : Nat) (hn : n < 256) :
    (UInt8.ofNat n).toNat = n := by
  simp
  omega

private theorem uint32_ofNat_toNat_lt (n : Nat) (hn : n < 4294967296) :
    (UInt32.ofNat n).toNat = n := by
  simp
  omega

private theorem uint32_ofNat_eq_of_toNat (v : UInt32) (n : Nat) (h : n = v.toNat) :
    UInt32.ofNat n = v := by
  rw [h, UInt32.ofNat_toNat]

private theorem uint8_ofNat_eq_of_toNat (b : UInt8) (n : Nat) (h : n = b.toNat) :
    UInt8.ofNat n = b := by
  rw [h, UInt8.ofNat_toNat]

/-- A14(b): Surjectivity / right-inverse: `decodeCanonLeb128 (encodeCanonLeb128 v) = some v`
    for every `v : UInt32` (`0..2^32 - 1`). -/
theorem a14_decode_encode (v : UInt32) :
    decodeCanonLeb128 (encodeCanonLeb128 v) = some v := by
  have hvlt : v.toNat < 4294967296 := v.toBitVec.isLt
  unfold encodeCanonLeb128
  by_cases h1 : v.toNat < 128
  · simp only [h1, ↓reduceIte, decodeCanonLeb128]
    rw [uint8_ofNat_toNat_lt v.toNat (by omega)]
    simp only [h1, ↓reduceIte]
    exact congrArg some (uint32_ofNat_eq_of_toNat v _ rfl)
  · by_cases h2 : v.toNat < 16384
    · simp only [h1, h2, ↓reduceIte, decodeCanonLeb128]
      rw [uint8_ofNat_toNat_lt _ (by omega), uint8_ofNat_toNat_lt _ (by omega)]
      have hcond : 128 ≤ v.toNat % 128 + 128 ∧ 1 ≤ v.toNat / 128 ∧ v.toNat / 128 < 128 := by omega
      simp only [hcond, and_self, ↓reduceIte]
      exact congrArg some (uint32_ofNat_eq_of_toNat v _ (by omega))
    · by_cases h3 : v.toNat < 2097152
      · simp only [h1, h2, h3, ↓reduceIte, decodeCanonLeb128]
        rw [uint8_ofNat_toNat_lt _ (by omega), uint8_ofNat_toNat_lt _ (by omega),
            uint8_ofNat_toNat_lt _ (by omega)]
        have hcond : 128 ≤ v.toNat % 128 + 128 ∧ 128 ≤ v.toNat / 128 % 128 + 128 ∧
            1 ≤ v.toNat / 16384 ∧ v.toNat / 16384 < 128 := by omega
        simp only [hcond, and_self, ↓reduceIte]
        exact congrArg some (uint32_ofNat_eq_of_toNat v _ (by omega))
      · by_cases h4 : v.toNat < 268435456
        · simp only [h1, h2, h3, h4, ↓reduceIte, decodeCanonLeb128]
          rw [uint8_ofNat_toNat_lt _ (by omega), uint8_ofNat_toNat_lt _ (by omega),
              uint8_ofNat_toNat_lt _ (by omega), uint8_ofNat_toNat_lt _ (by omega)]
          have hcond : 128 ≤ v.toNat % 128 + 128 ∧ 128 ≤ v.toNat / 128 % 128 + 128 ∧
              128 ≤ v.toNat / 16384 % 128 + 128 ∧
              1 ≤ v.toNat / 2097152 ∧ v.toNat / 2097152 < 128 := by omega
          simp only [hcond, and_self, ↓reduceIte]
          exact congrArg some (uint32_ofNat_eq_of_toNat v _ (by omega))
        · simp only [h1, h2, h3, h4, ↓reduceIte, decodeCanonLeb128]
          rw [uint8_ofNat_toNat_lt _ (by omega), uint8_ofNat_toNat_lt _ (by omega),
              uint8_ofNat_toNat_lt _ (by omega), uint8_ofNat_toNat_lt _ (by omega),
              uint8_ofNat_toNat_lt _ (by omega)]
          have hcond : 128 ≤ v.toNat % 128 + 128 ∧ 128 ≤ v.toNat / 128 % 128 + 128 ∧
              128 ≤ v.toNat / 16384 % 128 + 128 ∧ 128 ≤ v.toNat / 2097152 % 128 + 128 ∧
              1 ≤ v.toNat / 268435456 ∧ v.toNat / 268435456 ≤ 15 := by omega
          simp only [hcond, and_self, ↓reduceIte]
          exact congrArg some (uint32_ofNat_eq_of_toNat v _ (by omega))

/-- A14(c): Left-inverse: every byte list accepted by `decodeCanonLeb128` equals
    `encodeCanonLeb128 v`. -/
theorem a14_encode_decode (bs : List UInt8) (v : UInt32)
    (h : decodeCanonLeb128 bs = some v) :
    encodeCanonLeb128 v = bs := by
  match bs with
  | [] => simp [decodeCanonLeb128] at h
  | [b0] =>
    simp only [decodeCanonLeb128] at h
    split at h
    · next hb0 =>
      have hv := Option.some.inj h; subst hv
      have hn : (UInt32.ofNat b0.toNat).toNat = b0.toNat :=
        uint32_ofNat_toNat_lt _ (by omega)
      unfold encodeCanonLeb128
      rw [hn]; simp only [hb0, ↓reduceIte]
      exact congrArg (fun x => [x]) (uint8_ofNat_eq_of_toNat b0 _ rfl)
    · simp at h
  | [b0, b1] =>
    simp only [decodeCanonLeb128] at h
    split at h
    · next hcond =>
      have hb0lt : b0.toNat < 256 := b0.toBitVec.isLt
      have hv := Option.some.inj h; subst hv
      let val := b0.toNat - 128 + b1.toNat * 128
      have hn : (UInt32.ofNat val).toNat = val := uint32_ofNat_toNat_lt _ (by omega)
      unfold encodeCanonLeb128
      rw [hn]
      have hc1 : ¬(val < 128) := by omega
      have hc2 : val < 16384 := by omega
      simp only [hc1, hc2, ↓reduceIte]
      have e0 := uint8_ofNat_eq_of_toNat b0 (val % 128 + 128) (by omega)
      have e1 := uint8_ofNat_eq_of_toNat b1 (val / 128) (by omega)
      rw [e0, e1]
    · simp at h
  | [b0, b1, b2] =>
    simp only [decodeCanonLeb128] at h
    split at h
    · next hcond =>
      have hb0lt : b0.toNat < 256 := b0.toBitVec.isLt
      have hb1lt : b1.toNat < 256 := b1.toBitVec.isLt
      have hv := Option.some.inj h; subst hv
      let val := b0.toNat - 128 + (b1.toNat - 128) * 128 + b2.toNat * 16384
      have hn : (UInt32.ofNat val).toNat = val := uint32_ofNat_toNat_lt _ (by omega)
      unfold encodeCanonLeb128
      rw [hn]
      have hc1 : ¬(val < 128) := by omega
      have hc2 : ¬(val < 16384) := by omega
      have hc3 : val < 2097152 := by omega
      simp only [hc1, hc2, hc3, ↓reduceIte]
      have e0 := uint8_ofNat_eq_of_toNat b0 (val % 128 + 128) (by omega)
      have e1 := uint8_ofNat_eq_of_toNat b1 (val / 128 % 128 + 128) (by omega)
      have e2 := uint8_ofNat_eq_of_toNat b2 (val / 16384) (by omega)
      rw [e0, e1, e2]
    · simp at h
  | [b0, b1, b2, b3] =>
    simp only [decodeCanonLeb128] at h
    split at h
    · next hcond =>
      have hb0lt : b0.toNat < 256 := b0.toBitVec.isLt
      have hb1lt : b1.toNat < 256 := b1.toBitVec.isLt
      have hb2lt : b2.toNat < 256 := b2.toBitVec.isLt
      have hv := Option.some.inj h; subst hv
      let val := b0.toNat - 128 + (b1.toNat - 128) * 128 +
        (b2.toNat - 128) * 16384 + b3.toNat * 2097152
      have hn : (UInt32.ofNat val).toNat = val := uint32_ofNat_toNat_lt _ (by omega)
      unfold encodeCanonLeb128
      rw [hn]
      have hc1 : ¬(val < 128) := by omega
      have hc2 : ¬(val < 16384) := by omega
      have hc3 : ¬(val < 2097152) := by omega
      have hc4 : val < 268435456 := by omega
      simp only [hc1, hc2, hc3, hc4, ↓reduceIte]
      have e0 := uint8_ofNat_eq_of_toNat b0 (val % 128 + 128) (by omega)
      have e1 := uint8_ofNat_eq_of_toNat b1 (val / 128 % 128 + 128) (by omega)
      have e2 := uint8_ofNat_eq_of_toNat b2 (val / 16384 % 128 + 128) (by omega)
      have e3 := uint8_ofNat_eq_of_toNat b3 (val / 2097152) (by omega)
      rw [e0, e1, e2, e3]
    · simp at h
  | [b0, b1, b2, b3, b4] =>
    simp only [decodeCanonLeb128] at h
    split at h
    · next hcond =>
      have hb0lt : b0.toNat < 256 := b0.toBitVec.isLt
      have hb1lt : b1.toNat < 256 := b1.toBitVec.isLt
      have hb2lt : b2.toNat < 256 := b2.toBitVec.isLt
      have hb3lt : b3.toNat < 256 := b3.toBitVec.isLt
      have hv := Option.some.inj h; subst hv
      let val := b0.toNat - 128 + (b1.toNat - 128) * 128 +
        (b2.toNat - 128) * 16384 + (b3.toNat - 128) * 2097152 + b4.toNat * 268435456
      have hn : (UInt32.ofNat val).toNat = val := uint32_ofNat_toNat_lt _ (by omega)
      unfold encodeCanonLeb128
      rw [hn]
      have hc1 : ¬(val < 128) := by omega
      have hc2 : ¬(val < 16384) := by omega
      have hc3 : ¬(val < 2097152) := by omega
      have hc4 : ¬(val < 268435456) := by omega
      simp only [hc1, hc2, hc3, hc4, ↓reduceIte]
      have e0 := uint8_ofNat_eq_of_toNat b0 (val % 128 + 128) (by omega)
      have e1 := uint8_ofNat_eq_of_toNat b1 (val / 128 % 128 + 128) (by omega)
      have e2 := uint8_ofNat_eq_of_toNat b2 (val / 16384 % 128 + 128) (by omega)
      have e3 := uint8_ofNat_eq_of_toNat b3 (val / 2097152 % 128 + 128) (by omega)
      have e4 := uint8_ofNat_eq_of_toNat b4 (val / 268435456) (by omega)
      rw [e0, e1, e2, e3, e4]
    · simp at h
  | _ :: _ :: _ :: _ :: _ :: _ :: _ => simp [decodeCanonLeb128] at h

/-- A14(d): Injectivity of canonical LEB128 decoding: two valid byte lists decoding to the
    same `UInt32` are byte-for-byte identical. -/
theorem a14_decode_injective (bs1 bs2 : List UInt8) (v : UInt32)
    (h1 : decodeCanonLeb128 bs1 = some v) (h2 : decodeCanonLeb128 bs2 = some v) :
    bs1 = bs2 := by
  rw [← a14_encode_decode bs1 v h1, ← a14_encode_decode bs2 v h2]

/-- A14(e): Rejection of non-minimal `[0x80, 0x00]`, empty `[]`, overflow `[0x80,0x80,0x80,0x80,0x10]`,
    and 6-byte sequences. -/
theorem a14_rejects_noncanonical_and_overflow :
    decodeCanonLeb128 [0x80, 0x00] = none ∧
    decodeCanonLeb128 [] = none ∧
    decodeCanonLeb128 [0x80, 0x80, 0x80, 0x80, 0x10] = none ∧
    decodeCanonLeb128 [0x80, 0x80, 0x80, 0x80, 0x80, 0x01] = none := by
  decide

/-- Stream-prefix canonical LEB128 parser: consumes one canonical `1..5`-byte varint from the
    front of a byte stream and returns `(value, remaining_bytes)`. -/
def decodeCanonLeb128Prefix : List UInt8 → Option (UInt32 × List UInt8)
  | b0 :: rest =>
    if b0.toNat < 128 then
      some (UInt32.ofNat b0.toNat, rest)
    else
      match rest with
      | b1 :: rest1 =>
        if b1.toNat < 128 then
          if 1 ≤ b1.toNat then
            some (UInt32.ofNat ((b0.toNat - 128) + b1.toNat * 128), rest1)
          else none
        else
          match rest1 with
          | b2 :: rest2 =>
            if b2.toNat < 128 then
              if 1 ≤ b2.toNat then
                some (UInt32.ofNat ((b0.toNat - 128) + (b1.toNat - 128) * 128 +
                  b2.toNat * 16384), rest2)
              else none
            else
              match rest2 with
              | b3 :: rest3 =>
                if b3.toNat < 128 then
                  if 1 ≤ b3.toNat then
                    some (UInt32.ofNat ((b0.toNat - 128) + (b1.toNat - 128) * 128 +
                      (b2.toNat - 128) * 16384 + b3.toNat * 2097152), rest3)
                  else none
                else
                  match rest3 with
                  | b4 :: rest4 =>
                    if 1 ≤ b4.toNat ∧ b4.toNat ≤ 15 then
                      some (UInt32.ofNat ((b0.toNat - 128) + (b1.toNat - 128) * 128 +
                        (b2.toNat - 128) * 16384 + (b3.toNat - 128) * 2097152 +
                        b4.toNat * 268435456), rest4)
                    else none
                  | [] => none
              | [] => none
          | [] => none
      | [] => none
  | [] => none

/-- A14(f): Stream-prefix right-inverse: parsing from `encodeCanonLeb128 v ++ rest`
    recovers `v` and returns the exact trailing suffix `rest`. -/
theorem a14_prefix_decode_encode (v : UInt32) (rest : List UInt8) :
    decodeCanonLeb128Prefix (encodeCanonLeb128 v ++ rest) = some (v, rest) := by
  have hvlt : v.toNat < 4294967296 := v.toBitVec.isLt
  unfold encodeCanonLeb128
  by_cases h1 : v.toNat < 128
  · simp only [h1, ↓reduceIte, List.cons_append, List.nil_append, decodeCanonLeb128Prefix]
    rw [uint8_ofNat_toNat_lt v.toNat (by omega)]
    simp only [h1, ↓reduceIte]
    exact congrArg (fun x => some (x, rest)) (uint32_ofNat_eq_of_toNat v _ rfl)
  · by_cases h2 : v.toNat < 16384
    · simp only [h1, h2, ↓reduceIte, List.cons_append, List.nil_append, decodeCanonLeb128Prefix]
      rw [uint8_ofNat_toNat_lt _ (by omega), uint8_ofNat_toNat_lt _ (by omega)]
      have hc0 : ¬(v.toNat % 128 + 128 < 128) := by omega
      have hc1 : v.toNat / 128 < 128 := by omega
      have hc1p : 1 ≤ v.toNat / 128 := by omega
      simp only [hc0, hc1, hc1p, ↓reduceIte]
      exact congrArg (fun x => some (x, rest)) (uint32_ofNat_eq_of_toNat v _ (by omega))
    · by_cases h3 : v.toNat < 2097152
      · simp only [h1, h2, h3, ↓reduceIte, List.cons_append, List.nil_append, decodeCanonLeb128Prefix]
        rw [uint8_ofNat_toNat_lt _ (by omega), uint8_ofNat_toNat_lt _ (by omega),
            uint8_ofNat_toNat_lt _ (by omega)]
        have hc0 : ¬(v.toNat % 128 + 128 < 128) := by omega
        have hc1 : ¬(v.toNat / 128 % 128 + 128 < 128) := by omega
        have hc2 : v.toNat / 16384 < 128 := by omega
        have hc2p : 1 ≤ v.toNat / 16384 := by omega
        simp only [hc0, hc1, hc2, hc2p, ↓reduceIte]
        exact congrArg (fun x => some (x, rest)) (uint32_ofNat_eq_of_toNat v _ (by omega))
      · by_cases h4 : v.toNat < 268435456
        · simp only [h1, h2, h3, h4, ↓reduceIte, List.cons_append, List.nil_append, decodeCanonLeb128Prefix]
          rw [uint8_ofNat_toNat_lt _ (by omega), uint8_ofNat_toNat_lt _ (by omega),
              uint8_ofNat_toNat_lt _ (by omega), uint8_ofNat_toNat_lt _ (by omega)]
          have hc0 : ¬(v.toNat % 128 + 128 < 128) := by omega
          have hc1 : ¬(v.toNat / 128 % 128 + 128 < 128) := by omega
          have hc2 : ¬(v.toNat / 16384 % 128 + 128 < 128) := by omega
          have hc3 : v.toNat / 2097152 < 128 := by omega
          have hc3p : 1 ≤ v.toNat / 2097152 := by omega
          simp only [hc0, hc1, hc2, hc3, hc3p, ↓reduceIte]
          exact congrArg (fun x => some (x, rest)) (uint32_ofNat_eq_of_toNat v _ (by omega))
        · simp only [h1, h2, h3, h4, ↓reduceIte, List.cons_append, List.nil_append, decodeCanonLeb128Prefix]
          rw [uint8_ofNat_toNat_lt _ (by omega), uint8_ofNat_toNat_lt _ (by omega),
              uint8_ofNat_toNat_lt _ (by omega), uint8_ofNat_toNat_lt _ (by omega),
              uint8_ofNat_toNat_lt _ (by omega)]
          have hc0 : ¬(v.toNat % 128 + 128 < 128) := by omega
          have hc1 : ¬(v.toNat / 128 % 128 + 128 < 128) := by omega
          have hc2 : ¬(v.toNat / 16384 % 128 + 128 < 128) := by omega
          have hc3 : ¬(v.toNat / 2097152 % 128 + 128 < 128) := by omega
          have hc4 : 1 ≤ v.toNat / 268435456 ∧ v.toNat / 268435456 ≤ 15 := by omega
          simp only [hc0, hc1, hc2, hc3, hc4, and_self, ↓reduceIte]
          exact congrArg (fun x => some (x, rest)) (uint32_ofNat_eq_of_toNat v _ (by omega))

/-- A14(g): Stream-prefix left-inverse: any accepted prefix splits the input stream
    uniquely as `encodeCanonLeb128 v ++ rest`. -/
theorem a14_prefix_split (bs rest : List UInt8) (v : UInt32)
    (h : decodeCanonLeb128Prefix bs = some (v, rest)) :
    bs = encodeCanonLeb128 v ++ rest := by
  cases bs with
  | nil => simp [decodeCanonLeb128Prefix] at h
  | cons b0 r0 =>
    simp only [decodeCanonLeb128Prefix] at h
    split at h
    · next hb0 =>
      injection h with hp
      injection hp with hv hr
      subst hv; subst hr
      have eq1 : decodeCanonLeb128 [b0] = some (UInt32.ofNat b0.toNat) := by
        simp [decodeCanonLeb128, hb0]
      rw [a14_encode_decode [b0] _ eq1]; rfl
    · next hb0 =>
      cases r0 with
      | nil => simp at h
      | cons b1 r1 =>
        simp only at h
        split at h
        · next hb1 =>
          split at h
          · next hb1p =>
            injection h with hp
            injection hp with hv hr
            subst hv; subst hr
            have eq2 : decodeCanonLeb128 [b0, b1] =
                some (UInt32.ofNat ((b0.toNat - 128) + b1.toNat * 128)) := by
              have hc : 128 ≤ b0.toNat ∧ 1 ≤ b1.toNat ∧ b1.toNat < 128 := by omega
              simp [decodeCanonLeb128, hc]
            rw [a14_encode_decode [b0, b1] _ eq2]; rfl
          · simp at h
        · next hb1 =>
          cases r1 with
          | nil => simp at h
          | cons b2 r2 =>
            simp only at h
            split at h
            · next hb2 =>
              split at h
              · next hb2p =>
                injection h with hp
                injection hp with hv hr
                subst hv; subst hr
                have eq3 : decodeCanonLeb128 [b0, b1, b2] =
                    some (UInt32.ofNat ((b0.toNat - 128) + (b1.toNat - 128) * 128 +
                      b2.toNat * 16384)) := by
                  have hc : 128 ≤ b0.toNat ∧ 128 ≤ b1.toNat ∧ 1 ≤ b2.toNat ∧ b2.toNat < 128 := by omega
                  simp [decodeCanonLeb128, hc]
                rw [a14_encode_decode [b0, b1, b2] _ eq3]; rfl
              · simp at h
            · next hb2 =>
              cases r2 with
              | nil => simp at h
              | cons b3 r3 =>
                simp only at h
                split at h
                · next hb3 =>
                  split at h
                  · next hb3p =>
                    injection h with hp
                    injection hp with hv hr
                    subst hv; subst hr
                    have eq4 : decodeCanonLeb128 [b0, b1, b2, b3] =
                        some (UInt32.ofNat ((b0.toNat - 128) + (b1.toNat - 128) * 128 +
                          (b2.toNat - 128) * 16384 + b3.toNat * 2097152)) := by
                      have hc : 128 ≤ b0.toNat ∧ 128 ≤ b1.toNat ∧ 128 ≤ b2.toNat ∧
                          1 ≤ b3.toNat ∧ b3.toNat < 128 := by omega
                      simp [decodeCanonLeb128, hc]
                    rw [a14_encode_decode [b0, b1, b2, b3] _ eq4]; rfl
                  · simp at h
                · next hb3 =>
                  cases r3 with
                  | nil => simp at h
                  | cons b4 r4 =>
                    simp only at h
                    split at h
                    · next hb4 =>
                      injection h with hp
                      injection hp with hv hr
                      subst hv; subst hr
                      have eq5 : decodeCanonLeb128 [b0, b1, b2, b3, b4] =
                          some (UInt32.ofNat ((b0.toNat - 128) + (b1.toNat - 128) * 128 +
                            (b2.toNat - 128) * 16384 + (b3.toNat - 128) * 2097152 +
                            b4.toNat * 268435456)) := by
                        have hc : 128 ≤ b0.toNat ∧ 128 ≤ b1.toNat ∧ 128 ≤ b2.toNat ∧
                            128 ≤ b3.toNat ∧ 1 ≤ b4.toNat ∧ b4.toNat ≤ 15 := by omega
                        simp [decodeCanonLeb128, hc]
                      rw [a14_encode_decode [b0, b1, b2, b3, b4] _ eq5]; rfl
                    · simp at h

/-! ## Theorem A15: Exact Stripe Sub-Span Consumption Equivalence (`vpb ∈ {1, 2, 4, 8}`) -/

/-- Operational byte-fetching reader state `(bytesFetched, slotsRemainingInByte)`.
    Reading one code consumes a slot if available, else fetches a new byte with `vpb - 1`
    remaining slots. -/
def readCodes (vpb : Nat) : Nat → Nat × Nat → Nat × Nat
  | 0, st => st
  | k + 1, (fetched, rem) =>
    if rem = 0 then readCodes vpb k (fetched + 1, vpb - 1)
    else readCodes vpb k (fetched, rem - 1)

/-- Number of bytes fetched after reading `codesRead` values packed `vpb` per byte. -/
def bytesFetchedAfter (vpb codesRead : Nat) : Nat :=
  (readCodes vpb codesRead (0, 0)).1

private theorem readCodes_invariant (vpb : Nat) (hvpb : 0 < vpb) :
    ∀ k fetched rem, rem < vpb →
      (readCodes vpb k (fetched, rem)).1 =
      fetched + (if k ≤ rem then 0 else (k - rem + vpb - 1) / vpb) := by
  intro k
  induction k with
  | zero =>
    intro fetched rem _
    simp [readCodes]
  | succ k ih =>
    intro fetched rem hrem
    unfold readCodes
    by_cases hr0 : rem = 0
    · subst hr0
      simp only [↓reduceIte]
      rw [ih (fetched + 1) (vpb - 1) (by omega)]
      have hnot0 : ¬(k + 1 ≤ 0) := by omega
      simp only [hnot0, ↓reduceIte]
      split
      · next hk =>
        have h1 : (k + 1 - 0 + vpb - 1) / vpb = 1 := by
          have hge : 1 * vpb ≤ k + 1 - 0 + vpb - 1 := by omega
          have hlt : k + 1 - 0 + vpb - 1 < 2 * vpb := by omega
          exact Nat.div_eq_of_lt_le hge hlt
        omega
      · next hk =>
        have hstep : (k + 1 - 0 + vpb - 1) / vpb = 1 + (k - (vpb - 1) + vpb - 1) / vpb := by
          have heq : k + 1 - 0 + vpb - 1 = (k - (vpb - 1) + vpb - 1) + vpb := by omega
          rw [heq, Nat.add_div_right _ hvpb]
          omega
        omega
    · simp only [hr0, ↓reduceIte]
      rw [ih fetched (rem - 1) (by omega)]
      by_cases hk : k ≤ rem - 1
      · have hk1 : k + 1 ≤ rem := by omega
        simp [hk, hk1]
      · have hk1 : ¬(k + 1 ≤ rem) := by omega
        have heq : k - (rem - 1) = k + 1 - rem := by omega
        simp [hk, hk1, heq]

/-- A15(a): Operational equivalence: after reading `codesRead` values (`vpb > 0`), the
    number of fetched bytes equals the spec closed form `(codesRead + vpb - 1) / vpb`. -/
theorem a15_bytes_fetched_eq_closed_form (vpb codesRead : Nat) (hvpb : 0 < vpb) :
    bytesFetchedAfter vpb codesRead = (codesRead + vpb - 1) / vpb := by
  unfold bytesFetchedAfter
  rw [readCodes_invariant vpb hvpb codesRead 0 0 hvpb]
  by_cases h0 : codesRead = 0
  · subst h0
    have hdiv : (vpb - 1) / vpb = 0 := Nat.div_eq_of_lt (by omega)
    simp [hdiv]
  · have hnot : ¬(codesRead ≤ 0) := by omega
    simp [hnot]

/-- A15(b): Spec equivalence between the closed form `(codesRead + vpb - 1) / vpb = spanLen`
    and the explicit boundary condition (empty span iff 0 codes read; non-empty span iff
    last byte touched and no over-read) for any `vpb > 0`. -/
theorem a15_exact_consumption_iff (vpb codesRead spanLen : Nat) (hvpb : 0 < vpb) :
    (codesRead + vpb - 1) / vpb = spanLen ↔
      (spanLen = 0 ∧ codesRead = 0) ∨
      (0 < spanLen ∧ (spanLen - 1) * vpb < codesRead ∧ codesRead ≤ spanLen * vpb) := by
  constructor
  · intro heq
    cases spanLen with
    | zero =>
      left
      refine ⟨rfl, ?_⟩
      by_cases h0 : codesRead = 0
      · exact h0
      · have hge : vpb ≤ codesRead + vpb - 1 := by omega
        have hpos : 0 < (codesRead + vpb - 1) / vpb := Nat.div_pos hge hvpb
        omega
    | succ s =>
      right
      refine ⟨Nat.succ_pos s, ?_, ?_⟩
      · have h1 : (s + 1) * vpb ≤ codesRead + vpb - 1 := by
          have := Nat.mul_div_le (codesRead + vpb - 1) vpb
          rw [heq, Nat.mul_comm] at this
          exact this
        rw [Nat.add_mul, Nat.one_mul] at h1
        simp only [Nat.add_sub_cancel]
        omega
      · have hlt : codesRead + vpb - 1 < (s + 2) * vpb :=
          (Nat.div_lt_iff_lt_mul hvpb).1 (by omega)
        have hexp : (s + 2) * vpb = (s + 1) * vpb + vpb := by
          rw [Nat.add_mul (s + 1) 1 vpb, Nat.one_mul]
        omega
  · intro h
    rcases h with ⟨rfl, rfl⟩ | ⟨hpos, hlo, hhi⟩
    · exact Nat.div_eq_of_lt (by omega)
    · have h1 : spanLen * vpb ≤ codesRead + vpb - 1 := by
        have hmul : (spanLen - 1) * vpb + vpb = spanLen * vpb := by
          have hs : spanLen - 1 + 1 = spanLen := by omega
          calc
            (spanLen - 1) * vpb + vpb = (spanLen - 1) * vpb + 1 * vpb := by rw [Nat.one_mul]
            _ = (spanLen - 1 + 1) * vpb := (Nat.add_mul (spanLen - 1) 1 vpb).symm
            _ = spanLen * vpb := by rw [hs]
        omega
      have h2 : codesRead + vpb - 1 < (spanLen + 1) * vpb := by
        rw [Nat.add_mul, Nat.one_mul]
        omega
      exact Nat.div_eq_of_lt_le h1 h2

/-- A15(c): Instantiation for all 4 XUASTC LDR bit-packing widths `vpb ∈ {1, 2, 4, 8}`
    (`val_bits ∈ {8, 4, 2, 1}`). -/
theorem a15_exact_consumption_vpb_1_2_4_8 (vpb codesRead spanLen : Nat)
    (hvpb : vpb = 1 ∨ vpb = 2 ∨ vpb = 4 ∨ vpb = 8) :
    bytesFetchedAfter vpb codesRead = spanLen ↔
      (spanLen = 0 ∧ codesRead = 0) ∨
      (0 < spanLen ∧ (spanLen - 1) * vpb < codesRead ∧ codesRead ≤ spanLen * vpb) := by
  have hpos : 0 < vpb := by rcases hvpb with rfl | rfl | rfl | rfl <;> omega
  rw [a15_bytes_fetched_eq_closed_form vpb codesRead hpos]
  exact a15_exact_consumption_iff vpb codesRead spanLen hpos

/-! ## Theorem A16: Stripe Seam Rule (`R = 4 / gcd(bh, 4)`) -/

/-- Minimum block-row multiple per non-final stripe (`XUASTC-LDR-Stripes.md` §The Seam Rule). -/
def seamMultiple (bh : Nat) : Nat := 4 / Nat.gcd bh 4

/-- A16(a): `1 ≤ seamMultiple bh ≤ 4` for all `bh : Nat`. -/
theorem a16_seam_multiple_bounds (bh : Nat) :
    1 ≤ seamMultiple bh ∧ seamMultiple bh ≤ 4 := by
  unfold seamMultiple
  have hdvd : Nat.gcd bh 4 ∣ 4 := Nat.gcd_dvd_right bh 4
  have hpos : 0 < Nat.gcd bh 4 := Nat.gcd_pos_of_pos_right bh (by omega)
  have hle : Nat.gcd bh 4 ≤ 4 := Nat.le_of_dvd (by omega) hdvd
  exact ⟨Nat.div_pos hle hpos, Nat.div_le_self 4 _⟩

/-- A16(b): Every multiple of `R = 4 / gcd(bh, 4)` block rows lands on a 4-texel boundary:
    `4 ∣ (k * R * bh)` for all `bh, k : Nat`. -/
theorem a16_seam_multiple_divides (bh k : Nat) :
    4 ∣ (k * seamMultiple bh * bh) := by
  unfold seamMultiple
  let g := Nat.gcd bh 4
  have hg4 : g ∣ 4 := Nat.gcd_dvd_right bh 4
  have hgb : g ∣ bh := Nat.gcd_dvd_left bh 4
  rcases hgb with ⟨q, hq⟩
  refine ⟨k * q, ?_⟩
  have h4eq : 4 / g * g = 4 := Nat.div_mul_cancel hg4
  calc
    k * (4 / g) * bh = k * (4 / g) * (g * q) := by rw [hq]
    _ = k * ((4 / g) * g) * q := by
      rw [Nat.mul_assoc k (4 / g) (g * q), ← Nat.mul_assoc (4 / g) g q, ← Nat.mul_assoc]
    _ = k * 4 * q := by rw [h4eq]
    _ = 4 * (k * q) := by
      rw [Nat.mul_comm k 4, Nat.mul_assoc]

/-- A16(c): Minimality and exact characterization: `4 ∣ (m * bh) ↔ seamMultiple bh ∣ m`.
    Thus `R = seamMultiple bh` is the unique minimal positive stride aligning seams to 4 texels. -/
theorem a16_seam_multiple_minimal (bh m : Nat) :
    4 ∣ (m * bh) ↔ seamMultiple bh ∣ m := by
  unfold seamMultiple
  let g := Nat.gcd bh 4
  have hgpos : 0 < g := Nat.gcd_pos_of_pos_right bh (by omega)
  have hg4 : g ∣ 4 := Nat.gcd_dvd_right bh 4
  have hgb : g ∣ bh := Nat.gcd_dvd_left bh 4
  have h4eq : (4 / g) * g = 4 := Nat.div_mul_cancel hg4
  have hbeq : (bh / g) * g = bh := Nat.div_mul_cancel hgb
  have hcop : Nat.Coprime (4 / g) (bh / g) := by
    have h := Nat.gcd_div hgb hg4
    rw [Nat.gcd_comm] at h
    simpa [Nat.Coprime, g] using h
  constructor
  · intro hdvd
    rcases hdvd with ⟨t, ht⟩
    have hscaled : (4 / g) * t = m * (bh / g) := by
      have h1 : ((4 / g) * t) * g = (m * (bh / g)) * g := by
        calc
          ((4 / g) * t) * g = ((4 / g) * g) * t := by
            rw [Nat.mul_assoc, Nat.mul_comm t g, ← Nat.mul_assoc]
          _ = 4 * t := by rw [h4eq]
          _ = m * bh := ht.symm
          _ = m * ((bh / g) * g) := by rw [hbeq]
          _ = (m * (bh / g)) * g := by rw [Nat.mul_assoc]
      exact Nat.eq_of_mul_eq_mul_right hgpos h1
    have hdvd_prod : (4 / g) ∣ m * (bh / g) := ⟨t, hscaled.symm⟩
    exact hcop.dvd_of_dvd_mul_right hdvd_prod
  · intro ⟨k, hk⟩
    rw [hk, Nat.mul_comm (4 / g) k]
    exact a16_seam_multiple_divides bh k

/-- A16(d): Exact table check for all 6 ASTC block heights `{4, 5, 6, 8, 10, 12}`
    (`XUASTC-LDR-Stripes.md` §The Seam Rule). -/
theorem a16_seam_multiple_astc_heights :
    seamMultiple 4 = 1 ∧
    seamMultiple 8 = 1 ∧
    seamMultiple 12 = 1 ∧
    seamMultiple 6 = 2 ∧
    seamMultiple 10 = 2 ∧
    seamMultiple 5 = 4 := by
  decide

/-! ## Theorem A19: KTX2 64-Bit Overflow-Free Bounds, Mip Count & KVD Alignment -/

/-- A19(a): Exact overflow-free 64-bit bounds check (`XUASTC-LDR-Container-and-KTX2.md` §Normative Limits):
    `(ofs ≤ fl ∧ len ≤ fl - ofs) ↔ ofs.toNat + len.toNat ≤ fl.toNat`. -/
theorem a19_ktx2_u64_bounds_iff (ofs len fl : UInt64) :
    (ofs ≤ fl ∧ len ≤ fl - ofs) ↔ ofs.toNat + len.toNat ≤ fl.toNat := by
  constructor
  · rintro ⟨hofs, hlen⟩
    have h1 : ofs.toNat ≤ fl.toNat := UInt64.le_iff_toNat_le.mp hofs
    have h2 : len.toNat ≤ (fl - ofs).toNat := UInt64.le_iff_toNat_le.mp hlen
    rw [UInt64.toNat_sub_of_le fl ofs hofs] at h2
    omega
  · intro hsum
    have hofs : ofs ≤ fl := UInt64.le_iff_toNat_le.mpr (by omega)
    refine ⟨hofs, ?_⟩
    apply UInt64.le_iff_toNat_le.mpr
    rw [UInt64.toNat_sub_of_le fl ofs hofs]
    omega

/-- A19(b): Wrapping counterexample proving naive `ofs + len ≤ fl` is unsound on `UInt64`. -/
theorem a19_ktx2_naive_u64_add_unsound :
    let ofs : UInt64 := UInt64.ofNat (2 ^ 64 - 1)
    let len : UInt64 := 2
    let fl : UInt64 := 10
    ofs + len ≤ fl ∧ fl.toNat < ofs.toNat + len.toNat := by
  decide

/-- Maximum mipmap level count `floor(log2(max(w, h))) + 1` (`XUASTC-LDR-Container-and-KTX2.md`). -/
def maxLevelCount (w h : Nat) : Nat := Nat.log2 (max w h) + 1

/-- A19(c): For all valid KTX2 dimensions `1 ≤ w, h ≤ 16384`, `maxLevelCount w h ≤ 15 < 32`,
    so every mip index `p < levelCount` satisfies `p < 15 < 32` (preventing shift-overflow UB). -/
theorem a19_ktx2_level_count_le_15 (w h : Nat)
    (_hw_lo : 1 ≤ w) (hw_hi : w ≤ 16384) (_hh_lo : 1 ≤ h) (hh_hi : h ≤ 16384) :
    maxLevelCount w h ≤ 15 ∧ maxLevelCount w h < 32 := by
  unfold maxLevelCount
  have hmax : max w h < 2 ^ 15 := by
    have : 2 ^ 15 = 32768 := by decide
    omega
  have hlog : Nat.log2 (max w h) < 15 := (Nat.log2_lt (by omega)).2 hmax
  omega

/-- A19(d): Tightness at the maximum legal dimension `16384 × 16384`. -/
theorem a19_ktx2_level_count_max_tight : maxLevelCount 16384 16384 = 15 := by
  decide

/-- KVD 4-byte value padding `(4 - (kvl & 3)) & 3` (`XUASTC-LDR-Container-and-KTX2.md` §Key/Value Data). -/
def kvdPadding (kvl : Nat) : Nat := (4 - (kvl &&& 3)) &&& 3

/-- A19(e): KVD padding is in `[0, 3]`, aligns `kvl + kvdPadding kvl` to a multiple of 4,
    equals `(4 - kvl % 4) % 4`, and vanishes iff `4 ∣ kvl`. -/
theorem a19_kvd_padding_4byte_align (kvl : Nat) :
    kvdPadding kvl < 4 ∧
    4 ∣ (kvl + kvdPadding kvl) ∧
    kvdPadding kvl = (4 - kvl % 4) % 4 ∧
    (kvdPadding kvl = 0 ↔ 4 ∣ kvl) := by
  unfold kvdPadding
  have h1 : (kvl &&& 3) = kvl % 4 := Nat.and_two_pow_sub_one_eq_mod kvl 2
  have h2 : ((4 - (kvl &&& 3)) &&& 3) = (4 - (kvl &&& 3)) % 4 :=
    Nat.and_two_pow_sub_one_eq_mod _ 2
  rw [h2, h1]
  refine ⟨by omega, ?_, rfl, ?_⟩
  · refine ⟨(kvl + (4 - kvl % 4) % 4) / 4, ?_⟩
    omega
  · constructor <;> intro h <;> omega

end XuastcProofs.Container
