import Init

/-! # Adaptive count updates

Range-Coding §§Binary Model and Multi-Symbol Model. Frequencies include
all increments since the previous snapshot. The interval bound makes one
halving sufficient, even for the maximum supported alphabet. -/
set_option autoImplicit false
namespace XuastcLaws.Adaptation

def halve (xs : List Nat) := xs.map fun x => (x+1)/2

theorem rounding_cost (xs : List Nat) :
    xs.sum ≤ 2*(halve xs).sum ∧ 2*(halve xs).sum ≤ xs.sum + xs.length := by
  induction xs with
  | nil => simp [halve]
  | cons x xs ih =>
    change _ ≤ 2*((x+1)/2 :: halve xs).sum ∧ 2*((x+1)/2 :: halve xs).sum ≤ _
    simp only [List.sum_cons,List.length_cons]
    omega

theorem preserves_support (xs : List Nat) (h : ∀ x ∈ xs, 0 < x) :
    (halve xs).length = xs.length ∧ ∀ x ∈ halve xs, 0 < x := by
  refine ⟨by simp [halve],?_⟩
  intro x hx
  obtain ⟨v,hv,rfl⟩ := List.mem_map.mp hx
  have := h v hv
  omega

/-- Every increment happens once per decoded symbol, so a snapshot below
32768 plus one update interval stays within this lemma's hypothesis. -/
theorem one_halving (xs : List Nat) (alphabet : xs.length ≤ 2048)
    (total : xs.sum < 32768 + 8*(xs.length+6)) :
    (halve xs).sum < 32768 := by
  have := rounding_cost xs
  omega

theorem next_snapshot (before after : List Nat) (step : Nat)
    (alphabet : before.length ≤ 2048) (valid : before.sum < 32768)
    (interval : step ≤ 8*(before.length+6))
    (same : after.length = before.length) (increments : after.sum = before.sum+step) :
    (if after.sum ≥ 32768 then halve after else after).sum < 32768 := by
  split
  · exact one_halving after (by omega) (by omega)
  · omega

def grow (step cap : Nat) := min cap (5*step/4)

theorem schedule (step cap : Nat) (lo : 4 ≤ step) (hi : step ≤ cap) :
    step ≤ grow step cap ∧ grow step cap ≤ cap ∧
    (step < cap → step < grow step cap) := by
  unfold grow
  omega

/-- Lower-clamped update interval schedule matching `update_multi_model` for all alphabets
(including small alphabets `n = 2, 3` whose reset interval starts below `4`). -/
def growClamped (step cap : Nat) := min cap (max 4 (5*step/4))

theorem schedule_clamped (step cap : Nat) (hcap : step ≤ cap) (h4cap : 4 ≤ cap) :
    4 ≤ growClamped step cap ∧
    growClamped step cap ≤ cap ∧
    step ≤ growClamped step cap ∧
    (step < cap → step < growClamped step cap) := by
  unfold growClamped
  omega

/-- Witness showing unclamped `grow` stalls at `2` when `step = 2`, whereas `growClamped` advances to `4`. -/
theorem grow_counterexample :
    grow 2 100 = 2 ∧ growClamped 2 100 = 4 := by
  decide

/-- For small alphabets (`n = 2, 3`), the first update from reset interval `n` lands on `4`. -/
theorem first_update_small (n : Nat) (hn : 2 ≤ n) (hn4 : n ≤ 3) :
    growClamped n ((n + 6) * 8) = 4 := by
  unfold growClamped
  omega

/-- Binary model scaled probability (`BM_LEN_SHIFT = 13`, shift `31 - 13 = 18`) stays strictly inside `(0, 8192)`,
directly discharging `RangeDecoderSpec.decode_bit_step`. -/
theorem binary_prob_bounds (z tot : Nat) (hz : 0 < z) (hlt : z < tot) (htot : tot < 8192) :
    let p := (z * (2 ^ 31 / tot)) >>> 18
    0 < p ∧ p < 8192 := by
  dsimp only
  rw [Nat.shiftRight_eq_div_pow]
  have hscale : 2 ^ 18 ≤ 2 ^ 31 / tot := by
    have hle : 2 ^ 31 / 8192 ≤ 2 ^ 31 / tot :=
      Nat.div_le_div_left (by omega) (by omega)
    have hval : 2 ^ 31 / 8192 = 2 ^ 18 := by decide
    omega
  have hlo : 2 ^ 18 ≤ z * (2 ^ 31 / tot) := by
    have h1 := Nat.mul_le_mul_left z hscale
    have h2 : 1 * 2 ^ 18 ≤ z * 2 ^ 18 := Nat.mul_le_mul_right (2 ^ 18) hz
    omega
  have hhi : z * (2 ^ 31 / tot) < 2 ^ 31 := by
    have hlt' : z * (2 ^ 31 / tot) < tot * (2 ^ 31 / tot) :=
      Nat.mul_lt_mul_of_pos_right hlt (by omega)
    have hle' : tot * (2 ^ 31 / tot) ≤ 2 ^ 31 := Nat.mul_div_le (2 ^ 31) tot
    omega
  have h218 : 2 ^ 18 = 262144 := by decide
  have h231 : 2 ^ 31 = 8192 * 262144 := by decide
  rw [h218] at hlo ⊢
  omega

/-- The two-count representation used by implementations that store
zero and one counts separately. -/
def binary (z o : Nat) : Nat × Nat :=
  if z+o ≥ 8192 then ((z+1)/2, max 1 ((z+o+1)/2-(z+1)/2)) else (z,o)

theorem binary_invariant (z o : Nat) (hz : 0 < z) (ho : 0 < o)
    (bound : z+o < 8192+128) :
    let p := binary z o
    0 < p.1 ∧ 0 < p.2 ∧ p.1+p.2 < 8192 := by
  unfold binary
  split <;> simp only <;> omega

theorem prior_bit (percent : Nat) :
    let ones := min 15 (max 1 ((percent*16+50)/100))
    0 < ones ∧ 0 < 16-ones ∧ (16-ones)+ones = 16 := by
  omega
end XuastcLaws.Adaptation
