import Init

/-! # Section cursors and bounded binary codes

See XUASTC-LDR-Specification, Section and Bit Reading Rules, and
XUASTC-LDR-Stripes, Exact consumption. All positions are measured in bits.
A read relation admits error, stateful or pure implementations. -/
set_option autoImplicit false
namespace XuastcLaws

structure BitCursorSpec (σ : Type) where
  pos : σ → Nat
  capacity : σ → Nat
  read : σ → Nat → Nat → σ → Prop
  success : ∀ {a n v b}, read a n v b →
    pos b = pos a + n ∧ capacity b = capacity a ∧ pos b ≤ capacity b ∧ v < 2^n

namespace BitCursorSpec
variable {σ : Type} (C : BitCursorSpec σ)

/-- A trace records requested widths, including zero-width reads. -/
inductive Trace : σ → List Nat → σ → Prop
  | stop (a) : Trace a [] a
  | step {a b c n v ns} : C.read a n v b → Trace b ns c → Trace a (n::ns) c

theorem conservation {a b : σ} {ns : List Nat} (t : C.Trace a ns b) :
    C.pos b = C.pos a + ns.sum ∧ C.capacity b = C.capacity a := by
  induction t with
  | stop => simp
  | step h _ ih =>
    obtain ⟨hp,hc,_,_⟩ := C.success h
    simp only [List.sum_cons]
    omega

theorem trace_fits {a b : σ} {ns : List Nat} (t : C.Trace a ns b)
    (start : C.pos a ≤ C.capacity a) : C.pos a + ns.sum ≤ C.capacity a := by
  induction t with
  | stop => simpa
  | step h _ ih =>
    obtain ⟨hp,hc,hb,_⟩ := C.success h
    specialize ih hb
    rw [List.sum_cons]
    omega

theorem disjoint {a b c d : σ} {ns : List Nat} {n m x y : Nat}
    (r : C.read a n x b) (gap : C.Trace b ns c) (_s : C.read c m y d) :
    C.pos a + n ≤ C.pos c := by
  have := C.conservation gap
  have := (C.success r).1
  omega

/-- For a trace starting inside a packed byte, count bytes relative to
the start of the enclosing sub-span, including its initial bit offset. -/
theorem endsInLastByte {a b : σ} {ns : List Nat} (t : C.Trace a ns b) (bytes : Nat) :
    (C.pos b + 7)/8 = bytes ↔ C.pos a + ns.sum ≤ 8*bytes ∧ 8*bytes < C.pos a + ns.sum + 8 := by
  have := C.conservation t
  omega

theorem exact_span {a b : σ} {ns : List Nat} (t : C.Trace a ns b)
    (zero : C.pos a = 0) (bytes : Nat) :
    (C.pos b + 7)/8 = bytes ↔ ns.sum ≤ 8*bytes ∧ 8*bytes < ns.sum + 8 := by
  simpa [zero] using C.endsInLastByte t bytes

/-- Existence as well as safety of an entire schedule of bit reads under single-step totality. -/
theorem schedule_iff
    (total : ∀ a n, C.pos a + n ≤ C.capacity a → ∃ v b, C.read a n v b)
    (a : σ) (ns : List Nat) (start : C.pos a ≤ C.capacity a) :
    (∃ b, C.Trace a ns b) ↔ C.pos a + ns.sum ≤ C.capacity a := by
  constructor
  · rintro ⟨b, t⟩
    exact C.trace_fits t start
  · induction ns generalizing a with
    | nil => exact fun _ => ⟨a, .stop a⟩
    | cons n ns ih =>
      rw [List.sum_cons]
      intro fits
      obtain ⟨v, b, r⟩ := total a n (by omega)
      obtain ⟨move, cap, ok, _⟩ := C.success r
      obtain ⟨c, t⟩ := ih b ok (by omega)
      exact ⟨c, .step r t⟩
end BitCursorSpec

/-- Bridge between byte-aligned sub-spans and a nonzero initial bit position. -/
theorem relative_span (base used bytes : Nat) :
    (8 * base + used + 7) / 8 = base + bytes ↔
      used ≤ 8 * bytes ∧ 8 * bytes < used + 8 := by
  omega

/-- Packed side-stream bridge for bit widths `w ∈ {1, 2, 4, 8}` (`vpb = 8 / w`):
exact-consumption equivalence (`ceil(codes / vpb)` vs `ceil(codes * w / 8)`),
capacity equivalence, and non-crossing intra-byte coordinates. -/
theorem packed_exact_bytes (w codes len : Nat) (hw : w = 1 ∨ w = 2 ∨ w = 4 ∨ w = 8) :
    let vpb := 8 / w
    ((codes + vpb - 1) / vpb = len ↔ (codes * w + 7) / 8 = len) ∧
    (codes * w ≤ 8 * len ↔ codes ≤ len * vpb) ∧
    (codes * w) / 8 = codes / vpb ∧
    (codes * w) % 8 = (codes % vpb) * w := by
  rcases hw with rfl | rfl | rfl | rfl <;> dsimp only <;> omega

/-- Side-stream widths that pack an exact number of codes into each 8-bit byte. -/
def widthOk (w : Nat) : Prop := w = 1 ∨ w = 2 ∨ w = 4 ∨ w = 8

theorem widthOk_pos {w : Nat} (h : widthOk w) : 0 < w := by
  rcases h with rfl | rfl | rfl | rfl <;> decide

theorem widthOk_bytes {w : Nat} (h : widthOk w) : (8 / w) * w = 8 := by
  rcases h with rfl | rfl | rfl | rfl <;> decide

/-- Witness that widths outside `{1, 2, 4, 8}` do not pack an exact byte (`w = 3` leaves 2 bits). -/
theorem width_not_ok_counterexample :
    (8 / 3) * 3 = 6 ∧ (8 / 3) * 3 ≠ 8 := by decide

/-- Decoder-independent packed-width cursor state measuring consumed code count. -/
structure PackedCursor where
  codes : Nat

/-- Single-code packed read relation over an arbitrary total byte oracle `byteAt`. -/
def packedRead (w len : Nat) (byteAt : Nat → Nat)
    (a : PackedCursor) (n v : Nat) (b : PackedCursor) : Prop :=
  widthOk w ∧ n = w ∧ a.codes / (8 / w) < len ∧
  b.codes = a.codes + 1 ∧
  v = (byteAt (a.codes / (8 / w)) / 2 ^ ((a.codes % (8 / w)) * w)) % 2 ^ w

/-- Reusable `BitCursorSpec` instance for packed XUASTC side streams (`w ∈ {1, 2, 4, 8}`). -/
def packedCursor (w len : Nat) (byteAt : Nat → Nat) : BitCursorSpec PackedCursor where
  pos s := s.codes * w
  capacity _ := len * 8
  read := packedRead w len byteAt
  success := by
    intro a n v b h
    obtain ⟨hw, hn, hlt, hcodes, hv⟩ := h
    cases hn
    have hperpos : 0 < 8 / w := by
      rcases hw with rfl | rfl | rfl | rfl <;> decide
    have hmod := Nat.mod_lt a.codes hperpos
    have hdm := Nat.div_add_mod a.codes (8 / w)
    have hmul : (a.codes / (8 / w) + 1) * (8 / w) ≤ len * (8 / w) :=
      Nat.mul_le_mul_right (8 / w) (Nat.succ_le_of_lt hlt)
    rw [Nat.add_mul, Nat.one_mul] at hmul
    have hcodesLe : a.codes + 1 ≤ len * (8 / w) := by
      have hdm' : a.codes / (8 / w) * (8 / w) + a.codes % (8 / w) = a.codes := by
        rw [Nat.mul_comm]; exact hdm
      omega
    refine ⟨?_, ?_, ?_, ?_⟩
    · rw [hcodes, Nat.succ_mul]
    · rfl
    · rw [hcodes]
      have h1 : (a.codes + 1) * w ≤ (len * (8 / w)) * w :=
        Nat.mul_le_mul_right w hcodesLe
      have h2 : (len * (8 / w)) * w = len * ((8 / w) * w) := Nat.mul_assoc _ _ _
      rw [h2, widthOk_bytes hw] at h1
      exact h1
    · rw [hv]
      exact Nat.mod_lt _ (Nat.pow_pos (by decide))

/-- Bit-level capacity equivalence for unaligned byte-window checks. -/
theorem byteWindow (p n capacity : Nat) :
    p + n ≤ 8 * capacity ↔ (p % 8 + n + 7) / 8 + p / 8 ≤ capacity := by
  omega

/-- Generic LSB-first `n`-bit gather from any bit oracle. -/
def gatherLsb (bit : Nat → Nat) : Nat → Nat
  | 0 => 0
  | n+1 => gatherLsb bit n + bit n * 2^n

theorem gatherLsb_lt (bit : Nat → Nat) (n : Nat) (hb : ∀ i, bit i < 2) :
    gatherLsb bit n < 2^n := by
  induction n with
  | zero => simp [gatherLsb]
  | succ n ih =>
    rw [gatherLsb, Nat.pow_succ]
    have h : bit n = 0 ∨ bit n = 1 := by have := hb n; omega
    rcases h with h0 | h1
    · rw [h0]; simp; omega
    · rw [h1]; simp; omega

namespace Truncated
/-- Number of short prefixes in an alphabet of size n at depth k. -/
def cutoff (n k : Nat) := 2 * 2^k - n
def value (n k x bit : Nat) := if x < cutoff n k then x else 2*x+bit-cutoff n k

theorem bounded (n k x bit : Nat) (lo : 2^k ≤ n) (hi : n ≤ 2*2^k)
    (hx : x < 2^k) (hb : bit < 2) : value n k x bit < n := by
  unfold value cutoff
  split <;> omega

/-- Canonical prefix and optional extension, with zero as the unused bit. -/
def code (n k v : Nat) : Nat × Nat :=
  if v < cutoff n k then (v,0) else ((v+cutoff n k)/2,(v+cutoff n k)%2)

theorem roundtrip (n k v : Nat) (lo : 2^k ≤ n) (hi : n ≤ 2*2^k) (hv : v < n) :
    let c := code n k v
    c.1 < 2^k ∧ c.2 < 2 ∧ value n k c.1 c.2 = v := by
  unfold code value cutoff
  split <;> dsimp only <;> split <;> omega

theorem unique (n k x y a b : Nat) (ha : a < 2) (hb : b < 2)
    (eq : value n k x a = value n k y b) :
    x = y ∧ (cutoff n k ≤ x → a = b) := by
  unfold value at eq
  split at eq <;> split at eq <;> omega

/-- Tightness witness: an unguarded `bit = 2` (possible from non-conformant `get_bits(1)`) breaks `bounded`. -/
theorem truncated_bit2_counterexample : value 5 2 3 2 = 5 := by decide

/-- Tightness witness: an unguarded prefix `x = 2^k` breaks `bounded`. -/
theorem truncated_x_ge_counterexample : value 5 2 4 0 = 5 := by decide
end Truncated
end XuastcLaws
