import Init

/-! # Weight-grid DCT, sparse IDCT and pixel-domain bounds

Weight-Grid-DCT §§Zigzag Order Generation, AC Symbols and The Reference
Transcoder's IDCT. Arithmetic operations are parameters so the refinement
does not silently use associativity, distributivity or FMA contraction.
Shader-and-In-Loop-Deblocking, CPU filter. -/
set_option autoImplicit false
namespace XuastcLaws

namespace Scan
/-- First and last column of a rectangular zigzag diagonal. -/
def lo (h s : Nat) := s+1-h
def hi (w s : Nat) := min s (w-1)
def column (w h s i : Nat) :=
  if s%2 = 1 then lo h s + hi w s - i else i

theorem diagonal (w h s i : Nat) (hw : 0 < w) (a : lo h s ≤ i) (b : i ≤ hi w s) :
    let x := column w h s i
    x < w ∧ s-x < h ∧ x + (s-x) = s ∧ column w h s x = i := by
  have hs : i ≤ s := Nat.le_trans b (Nat.min_le_left _ _)
  have hw' : i ≤ w-1 := Nat.le_trans b (Nat.min_le_right _ _)
  have hlo : s+1-h ≤ i := a
  have h1 : hi w s ≤ s := Nat.min_le_left _ _
  have h2 : hi w s ≤ w-1 := Nat.min_le_right _ _
  unfold column
  by_cases odd : s%2 = 1 <;> simp [odd,lo] at * <;> omega

theorem index_bound (w h s i : Nat) (hw : 0 < w) (a : lo h s ≤ i) (b : i ≤ hi w s) :
    let x := column w h s i
    x+(s-x)*w < w*h := by
  obtain ⟨hx,hy,_⟩ := diagonal w h s i hw a b
  have k := Nat.mul_le_mul_right w hy
  rw [Nat.succ_mul,Nat.mul_comm h] at k
  omega

/-- A non-EOB run must leave a coefficient position inside the plane. -/
inductive Coeffs (total : Nat) : Nat → List Nat → Prop
  | stop {pos} : pos ≤ total → Coeffs total pos []
  | put {pos run rest} : pos+run < total → Coeffs total (pos+run+1) rest →
      Coeffs total pos ((pos+run)::rest)

theorem sparse_bounds {n p : Nat} {xs : List Nat} (h : Coeffs n p xs) :
    p + xs.length ≤ n ∧ (∀ i ∈ xs, p ≤ i ∧ i < n) ∧ xs.Pairwise (· < ·) := by
  induction h with
  | stop hp => simp [hp]
  | put h _ ih =>
    rw [List.length_cons,List.pairwise_cons]
    refine ⟨by omega,?_,?_,ih.2.2⟩
    · intro i hi
      rcases List.mem_cons.mp hi with rfl | m
      · omega
      · have := ih.2.1 i m
        omega
    · intro i m
      have := ih.2.1 i m
      omega

theorem dc_bound (symbol : Nat) (small : Bool)
    (ok : symbol < if small then 9 else 33) :
    symbol*(if small then 8 else 2) ≤ 64 := by
  cases small <;> simp at * <;> omega
end Scan

/-- Low-level operation order is explicit. A coefficient carries the
vertical basis, signed amplitude and horizontal basis in that order. -/
structure Arithmetic (α : Type) where
  add : α → α → α
  mul : α → α → α

namespace Arithmetic
variable {α I : Type} (A : Arithmetic α)
def accumulate (v : α) (term : α × α × α) :=
  A.add v (A.mul (A.mul term.1 term.2.1) term.2.2)

/-- A concrete matrix update can be certified one point at a time.
The fold preserves the order and the grouping of all operations. -/
theorem pointwise {M C : Type} (get : M → I → α) (update : M → C → M)
    (term : I → C → α × α × α)
    (one : ∀ m c i, get (update m c) i = A.accumulate (get m i) (term i c))
    (xs : List C) (m : M) (i : I) :
    get (xs.foldl update m) i =
      (xs.map (term i)).foldl A.accumulate (get m i) := by
  induction xs generalizing m with
  | nil => rfl
  | cons x xs ih => simp only [List.foldl_cons,List.map_cons,ih,one]
end Arithmetic

namespace Pixels
theorem edge_range (a b c l h : Nat) (ha : l ≤ a ∧ a ≤ h)
    (hb : l ≤ b ∧ b ≤ h) (hc : l ≤ c ∧ c ≤ h) :
    l ≤ (a+b+c+1)/3 ∧ (a+b+c+1)/3 ≤ h := by omega

theorem corner_range (a b c d e l h : Nat) (ha : l ≤ a ∧ a ≤ h)
    (hb : l ≤ b ∧ b ≤ h) (hc : l ≤ c ∧ c ≤ h)
    (hd : l ≤ d ∧ d ≤ h) (he : l ≤ e ∧ e ≤ h) :
    l ≤ (a+2*b+c+d+e+3)/6 ∧ (a+2*b+c+d+e+3)/6 ≤ h := by omega

theorem crop_index (stride paddedHeight w h x y channel : Nat)
    (width : w ≤ stride) (height : h ≤ paddedHeight) (px : x < w)
    (py : y < h) (ch : channel < 4) :
    4*(y*stride+x)+channel < 4*stride*paddedHeight := by
  have a := Nat.mul_le_mul_right stride (show y+1 ≤ paddedHeight by omega)
  rw [Nat.succ_mul,Nat.mul_comm paddedHeight] at a
  rw [Nat.mul_assoc]
  omega

/-- A cropped image dimension fits inside its rounded-up block-padded extent. -/
theorem padded_cover (n b : Nat) (hb : 0 < b) : n ≤ ((n + b - 1) / b) * b := by
  have h := Nat.mod_add_div (n + b - 1) b
  have r := Nat.mod_lt (n + b - 1) hb
  rw [Nat.mul_comm] at h
  omega
end Pixels
end XuastcLaws
