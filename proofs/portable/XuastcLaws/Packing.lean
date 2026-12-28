import Init

/-! # ASTC Physical Packing Guide §§3, 5, 6

The contract for a bundle is deliberately local. Supply a right inverse for
full tuples and a bound for short tuples. The decoder may accept redundant
codes. A separate minimality law recovers the canonical representative. -/
set_option autoImplicit false
namespace XuastcLaws

structure BundleSpec where
  radix : Nat
  groupSize : Nat
  width : Nat → Nat
  encode : Nat → Nat
  decode : Nat → Nat
  nonzero : 0 < radix
  inverse : ∀ i, i < radix^groupSize → decode (encode i) = i
  fits : ∀ n i, 1 ≤ n → n ≤ groupSize → i < radix^n → encode i < 2^(width n)

namespace BundleSpec
variable (B : BundleSpec)

theorem short_inverse (n i : Nat) (hn : 1 ≤ n) (hm : n ≤ B.groupSize)
    (hi : i < B.radix^n) :
    B.decode (B.encode i % 2^B.width n) = i := by
  rw [Nat.mod_eq_of_lt (B.fits n i hn hm hi)]
  exact B.inverse i (Nat.lt_of_lt_of_le hi (Nat.pow_le_pow_right B.nonzero hm))

theorem injective (i j : Nat) (hi : i < B.radix^B.groupSize) (hj : j < B.radix^B.groupSize)
    (eq : B.encode i = B.encode j) : i = j := by
  rw [← B.inverse i hi, eq, B.inverse j hj]

/-- Decoding then re-encoding canonicalizes redundant representations. -/
theorem canonical (c : Nat) (valid : B.decode c < B.radix^B.groupSize)
    (least : ∀ x, B.decode x = B.decode c → B.encode (B.decode c) ≤ x) :
    B.encode (B.decode c) ≤ c ∧
    B.encode (B.decode (B.encode (B.decode c))) = B.encode (B.decode c) := by
  exact ⟨least c rfl, congrArg B.encode (B.inverse _ valid)⟩

/-- Kernel-checkable Boolean audit of `BundleSpec`'s inverse and short-tail width obligations. -/
def checkTuple (r m : Nat) (width enc dec : Nat → Nat) (i : Nat) : Bool :=
  dec (enc i) == i && ((List.range m).all fun j =>
    decide (i < r^(j+1) → enc i < 2^(width (j+1))))

/-- Build a `BundleSpec` from a kernel-checked Boolean certificate over `0 .. r^m - 1`
    (verified with `decide`, requiring no `native_decide` or compiler trust). -/
def bundleOfCheck (r m : Nat) (width enc dec : Nat → Nat) (hr : 0 < r)
    (cert : (List.range (r^m)).all (checkTuple r m width enc dec) = true) : BundleSpec where
  radix := r
  groupSize := m
  width := width
  encode := enc
  decode := dec
  nonzero := hr
  inverse := by
    intro i hi
    have h := List.all_eq_true.mp cert i (List.mem_range.mpr hi)
    exact eq_of_beq (Bool.and_eq_true_iff.mp h).1
  fits := by
    intro n i hn hm hi
    have bound := Nat.lt_of_lt_of_le hi (Nat.pow_le_pow_right hr hm)
    have h := List.all_eq_true.mp cert i (List.mem_range.mpr bound)
    have e := List.all_eq_true.mp (Bool.and_eq_true_iff.mp h).2 (n-1) (List.mem_range.mpr (by omega))
    rw [Nat.sub_add_cancel hn] at e
    exact of_decide_eq_true e hi

/-- Directly obtain short-tail round-trip from a kernel-checked `checkTuple` certificate. -/
theorem tailCode (r m : Nat) (width enc dec : Nat → Nat) (hr : 0 < r)
    (cert : (List.range (r^m)).all (checkTuple r m width enc dec) = true)
    (n i : Nat) (hn : 1 ≤ n) (hm : n ≤ m) (hi : i < r^n) :
    dec (enc i % 2^width n) = i :=
  (bundleOfCheck r m width enc dec hr cert).short_inverse n i hn hm hi
end BundleSpec

namespace Fields
/-- Put the low field below the high field, without any machine-word casts. -/
def join (width low high : Nat) := low + 2^width * high

theorem split_join (w x y : Nat) (h : x < 2^w) :
    join w x y % 2^w = x ∧ join w x y / 2^w = y := by
  unfold join
  rw [Nat.add_mul_mod_self_left, Nat.mod_eq_of_lt h,
      Nat.add_mul_div_left _ _ (by omega : 0 < 2^w), Nat.div_eq_of_lt h, Nat.zero_add]
  exact ⟨rfl,rfl⟩

theorem join_fits (w k x y : Nat) (hx : x < 2^w) (hy : y < 2^k) :
    join w x y < 2^(w+k) := by
  unfold join
  rw [Nat.pow_add]
  have h := Nat.mul_le_mul_left (2^w) (show y+1 ≤ 2^k from hy)
  rw [Nat.mul_succ] at h
  omega

/-- Covers the endpoint region (including unused padding), high selectors,
and reversed weight payload. The caller supplies already encoded fields. -/
def physical (hdrBits epBits selectorBits hdr ep selector weights : Nat) :=
  join hdrBits hdr (join epBits ep (join selectorBits selector weights))

theorem physical_roundtrip (a b c d h e s w : Nat) (layout : a+b+c+d = 128)
    (hh : h < 2^a) (he : e < 2^b) (hs : s < 2^c) (hw : w < 2^d) :
    let z := physical a b c h e s w
    z < 2^128 ∧ z % 2^a = h ∧ z / 2^a % 2^b = e ∧
    z / 2^a / 2^b % 2^c = s ∧ z / 2^a / 2^b / 2^c = w := by
  have hc := join_fits c d s w hs hw
  have hb := join_fits b (c+d) e _ he hc
  have ha := join_fits a (b+(c+d)) h _ hh hb
  rw [show a+(b+(c+d)) = 128 by omega] at ha
  unfold physical
  exact ⟨ha,(split_join _ _ _ hh).1,by
    rw [(split_join a h _ hh).2,(split_join b e _ he).1],by
    rw [(split_join a h _ hh).2,(split_join b e _ he).2,(split_join c s _ hs).1],by
    rw [(split_join a h _ hh).2,(split_join b e _ he).2,(split_join c s _ hs).2]⟩

/-- Raw XUASTC bundles use ordinary positional arithmetic. -/
theorem digit_step (r x tail : Nat) (h : x < r) :
    (x+r*tail)%r = x ∧ (x+r*tail)/r = tail := by
  rw [Nat.add_mul_mod_self_left,Nat.mod_eq_of_lt h,Nat.add_mul_div_left _ _ (by omega : 0 < r),
    Nat.div_eq_of_lt h, Nat.zero_add]
  exact ⟨rfl,rfl⟩

/-- BISE trit/quint bit-width chunking (whole groups + short tail) and Khronos equivalence. -/
theorem bise_group_width (n : Nat) :
    (8*n+4)/5 = 8*(n/5) + (8*(n%5)+4)/5 ∧
    (7*n+2)/3 = 7*(n/3) + (7*(n%3)+2)/3 ∧
    (8*n+4)/5 = n + (3*n+4)/5 ∧
    (7*n+2)/3 = 2*n + (n+2)/3 := by
  omega

/-- Reassemble the lowest `k` little-endian bytes of `x`. -/
def leByteSum (x : Nat) : Nat → Nat
  | 0 => 0
  | k+1 => leByteSum x k + ((x / 2^(8*k)) % 256) * 2^(8*k)

/-- Little-endian `k`-byte serialization and reassembly round-trips modulo `2^(8*k)`. -/
theorem leByteSum_roundtrip (x k : Nat) :
    leByteSum x k = x % 2^(8*k) := by
  induction k with
  | zero => simp [leByteSum]; omega
  | succ k ih =>
    rw [leByteSum, ih]
    have hpow : 2^(8*(k+1)) = 2^(8*k) * 256 := by
      rw [Nat.mul_add, Nat.pow_add]
    rw [hpow, Nat.mod_mul, Nat.mul_comm (2^(8*k))]

/-- Canonical 5-byte `u32` LEB128 final-byte constraint (`last ∈ [1, 15]`). -/
theorem leb_fifth (low last : Nat) (fit : low < 2^28) :
    (2^28 ≤ low + last * 2^28 ∧ low + last * 2^28 < 2^32) ↔
      1 ≤ last ∧ last ≤ 15 := by
  omega

/-- Canonical 2-byte LEB128 range and digit recovery. -/
theorem leb_two (a b : Nat) (ha : 128 ≤ a) (hb : a < 256)
    (hc : 1 ≤ b) (hd : b < 128) :
    let x := a % 128 + (b % 128) * 128
    128 ≤ x ∧ x < 16384 ∧ x % 128 = a - 128 ∧ x / 128 = b := by
  dsimp only
  omega
end Fields
end XuastcLaws
