import Init

/-! # Reversed physical weight field

ASTC Physical Packing Guide §§3 and 7. Only the weight field is mirrored.
High selector bits stay outside the field. This definition is a mathematical
specification by width, independent of an implementation's word size. -/
set_option autoImplicit false
namespace XuastcLaws

def mirror : Nat → Nat → Nat
  | 0, _ => 0
  | n+1, x => mirror n (x/2) + 2^n*(x%2)

theorem mirror_fits (n x : Nat) : mirror n x < 2^n := by
  induction n generalizing x with
  | zero => simp [mirror]
  | succ n ih =>
    rw [mirror, Nat.pow_succ]
    have h := ih (x/2)
    have b : x%2 = 0 ∨ x%2 = 1 := by omega
    rcases b with b | b <;> rw [b] <;> simp <;> omega

theorem mirror_high (n x b : Nat) (hx : x < 2^n) (hb : b < 2) :
    mirror (n+1) (x+2^n*b) = 2*mirror n x + b := by
  induction n generalizing x with
  | zero =>
    have : x = 0 := by omega
    simp [mirror,this,Nat.mod_eq_of_lt hb]
  | succ n ih =>
    have lt : x/2 < 2^n := by rw [Nat.pow_succ] at hx; omega
    rw [mirror, Nat.pow_succ, Nat.mul_comm (2^n) 2, Nat.mul_assoc,
      Nat.add_mul_div_left _ _ (by decide : 0 < 2), Nat.add_mul_mod_self_left, ih _ lt,
      (show mirror (n+1) x = mirror n (x/2) + 2^n*(x%2) from rfl), Nat.mul_assoc]
    omega

theorem mirror_inverse (n x : Nat) (hx : x < 2^n) : mirror n (mirror n x) = x := by
  induction n generalizing x with
  | zero => simp [mirror]; omega
  | succ n ih =>
    rw [(show mirror (n+1) x = mirror n (x/2) + 2^n*(x%2) from rfl), mirror_high _ _ _ (mirror_fits _ _) (by omega)]
    rw [Nat.pow_succ] at hx
    rw [ih _ (by omega)]
    omega

/-- Tail-recursive accumulator form of `mirror` (for iterative/loop bit-reversal bridges). -/
def mirrorAcc : Nat → Nat → Nat → Nat
  | 0, _, acc => acc
  | n+1, x, acc => mirrorAcc n (x/2) (2*acc + x%2)

theorem mirrorAcc_eq (n x acc : Nat) :
    mirrorAcc n x acc = mirror n x + 2^n * acc := by
  induction n generalizing x acc with
  | zero => simp [mirrorAcc, mirror]
  | succ n ih =>
    rw [mirrorAcc, ih, mirror, Nat.pow_succ]
    have h1 : 2^n * (2 * acc + x % 2) = 2^n * 2 * acc + 2^n * (x % 2) := by
      rw [Nat.mul_add, ← Nat.mul_assoc]
    omega

theorem mirrorAcc_zero (n x : Nat) : mirrorAcc n x 0 = mirror n x := by
  rw [mirrorAcc_eq, Nat.mul_zero, Nat.add_zero]

/-- Bit `i` of an `n`-bit mirrored value is bit `n - 1 - i` of the input. -/
theorem bit_mirror (n x i : Nat) (hi : i < n) :
    (mirror n x / 2 ^ i) % 2 = (x / 2 ^ (n - 1 - i)) % 2 := by
  induction n generalizing x i with
  | zero => omega
  | succ n ih =>
    rw [mirror]
    by_cases h : i = n
    · subst i
      rw [Nat.add_mul_div_left _ _ (Nat.pow_pos (by decide : 0 < 2)),
          Nat.div_eq_of_lt (mirror_fits n (x / 2)), Nat.zero_add,
          Nat.mod_mod, show n + 1 - 1 - n = 0 by omega, Nat.pow_zero, Nat.div_one]
    · have hin : i < n := by omega
      have hpow : 2 ^ n = 2 ^ i * (2 * 2 ^ (n - 1 - i)) := by
        rw [← Nat.pow_succ', ← Nat.pow_add]
        exact congrArg (2 ^ ·) (by omega)
      rw [hpow, Nat.mul_assoc, Nat.add_mul_div_left _ _ (Nat.pow_pos (by decide : 0 < 2)),
          Nat.mul_assoc, Nat.add_mul_mod_self_left, ih (x / 2) i hin, Nat.div_div_eq_div_mul,
          show 2 * 2 ^ (n - 1 - i) = 2 ^ (n + 1 - 1 - i) by
            rw [← Nat.pow_succ']
            exact congrArg (2 ^ ·) (by omega)]

/-- Boolean `testBit` form of `bit_mirror`. -/
theorem testBit_mirror (n x i : Nat) (hi : i < n) :
    (mirror n x).testBit i = x.testBit (n - 1 - i) := by
  simp only [Nat.testBit, Nat.shiftRight_eq_div_pow, Nat.one_and_eq_mod_two, bit_mirror n x i hi]

/-- Splitting an `(a + b)`-bit reversal across a low `a`-bit word and a high `b`-bit word. -/
theorem mirror_split (a b lo hi : Nat) (hlo : lo < 2 ^ a) :
    mirror (a + b) (lo + 2 ^ a * hi) = mirror b hi + 2 ^ b * mirror a lo := by
  induction a generalizing lo with
  | zero =>
    have h0 : lo = 0 := by omega
    subst h0
    simp [mirror]
  | succ a ih =>
    rw [show a + 1 + b = (a + b) + 1 by omega, mirror]
    have hpow : 2 ^ (a + 1) * hi = 2 * (2 ^ a * hi) := by
      rw [Nat.pow_succ, Nat.mul_comm (2 ^ a) 2, Nat.mul_assoc]
    rw [hpow, Nat.add_mul_div_left _ _ (by decide : 0 < 2), Nat.add_mul_mod_self_left]
    have hlo' : lo / 2 < 2 ^ a := by
      rw [Nat.pow_succ] at hlo
      omega
    rw [ih (lo / 2) hlo', mirror, Nat.mul_add, Nat.pow_add, Nat.mul_comm (2 ^ a) (2 ^ b),
        Nat.mul_assoc (2 ^ b) (2 ^ a) (lo % 2)]
    omega

/-- 128-bit physical ASTC block reversal splits into two 64-bit word reversals. -/
theorem mirror_word128 (lo hi : Nat) (hlo : lo < 2 ^ 64) :
    mirror 128 (lo + 2 ^ 64 * hi) = mirror 64 hi + 2 ^ 64 * mirror 64 lo :=
  mirror_split 64 64 lo hi hlo
end XuastcLaws
