# Khronos ASTC LDR Quick-Reference & Decode Notes

This concise cheat sheet highlights the key formulas and classic pitfalls of the public **[Khronos Data Format Specification — ASTC Chapter](https://registry.khronos.org/DataFormat/)** (Chapter 23 in both v1.3 and v1.4; sections below are cited by title alongside v1.3/v1.4 numbers where v1.4 shifted down by 1 after merging §23.14/§23.15). For the complete bit-level physical block packing algorithm (11-bit block mode table, canonical 5-trit / 3-quint BISE tables, and exact `m_ISE_to_val` tables), see the companion **[ASTC Physical Packing Guide](ASTC-Physical-Packing-Guide)**.

> [!IMPORTANT]
> **XUASTC LDR Subset — What You Do NOT Need from Full Khronos ASTC**
>
> You do **not** need a full 3D/HDR ASTC implementation to decode XUASTC LDR or pass `corpus/astc_unit/`:
> - **2D LDR only:** NO 3D block sizes, NO HDR CEMs (`2, 3, 7, 11, 14, 15`), NO HDR void-extent (`bit 9 == 1`), NO FP16 / RGB9E5 output.
> - **Only 8 LDR CEMs:** `0, 4, 6, 8, 9, 10, 12, 13` (**NO** `CEM 1` Luminance Base+Offset or `CEM 5` Luma+Alpha Base+Offset).
> - **1–3 subsets (partitions) only:** NO 4-partition blocks.
> - **Dual-plane only on 1-partition blocks:** NO dual-plane multi-partition blocks.
> - *(Note: XUASTC LDR itself always assigns the same CEM to all subsets of a multi-partition block, while `corpus/astc_unit/` also includes class-adjacent heterogeneous multi-CEM 2/3-subset blocks using only those 8 CEMs to exercise the full ASTC multi-CEM header.)*

---

## 1. Physical 128-Bit Block Layout & BISE Packing

A physical ASTC block is 128 bits stored little-endian (`bit k` is `(bytes[k >> 3] >> (k & 7)) & 1`):

- **Bits `0..10`:** 11-bit Block Mode (*Block Mode*, v1.3 §23.10 / v1.4 §23.10) encoding `(grid_width, grid_height, weight_ise_range, dual_plane)`. Legal weight grids satisfy `2 <= gw <= block_width`, `2 <= gh <= block_height`, `total_weights = (dual ? 2 : 1) * gw * gh <= 64`, and `weight_bits in [24, 96]`.
- **Bits `11..12`:** `num_partitions - 1` (`0..2` for 1–3 subsets).
- **CEM & Partition Header** (*Color Endpoint Mode*, v1.3 §23.11 / v1.4 §23.11):
  - **1 subset (`parts == 1`):** 4-bit CEM at bits `13..16`; endpoint BISE stream starts at bit `17`.
  - **2–3 subsets (`parts > 1`):** 10-bit `partition_id` at bits `13..22`, followed by 6-bit `cem_field` at bits `23..28`; endpoint BISE stream starts at bit `29`:
    - If `(cem_field & 3) == 0` (**all subsets share one CEM**, always used by XUASTC LDR): `cem = cem_field >> 2` for every subset; `extra_cem_bits = 0`.
    - If `(cem_field & 3) != 0` (**heterogeneous multi-CEM**): `base_class = (cem_field & 3) - 1`; `extra_cem_bits = 3 * parts - 4` (`2` bits for 2 subsets, `5` bits for 3 subsets). Extract those `extra_cem_bits` as `extra_cem_val` from directly below the weights and form the `(3 * parts)`-bit word `W = (extra_cem_val << 4) | (cem_field >> 2)`. From LSB to MSB, `W` stores **grouped** class-offset bits `C_0..C_{parts-1}` (1 bit each, at bits `0..parts-1`) followed by 2-bit mode fields `M_0..M_{parts-1}` (at bits `parts + 2*i .. parts + 2*i + 1`), giving `cem_i = ((base_class + C_i) << 2) | M_i`.
- **Weights (from bit 127 downwards):** The weight BISE bitstream (*Weight Decoding*, v1.3 §23.16 / v1.4 §23.15) is **bit-reversed** and packed from bit `127` downwards (`bit 127` is weight stream bit `0`).
- **`extra_cem_bits` and Dual-Plane CCS order (Critical Layout Rule!):**
  - On **100% of valid XUASTC LDR blocks, `extra_cem_bits` is ALWAYS `0` for two independent reasons**: (1) dual-plane mode only occurs on 1-partition blocks, and (2) XUASTC LDR only emits homogeneous CEMs where `(cem_field & 3) == 0` on 2- and 3-partition blocks.
  - For general Khronos ASTC blocks (including heterogeneous multi-CEM and multi-partition dual-plane blocks): `extra_cem_val` (`extra_cem_bits` bits) sits **immediately below the weight bits** at `bits[128 - weight_bits - extra_cem_bits .. 128 - weight_bits - 1]` (LSB-first, not bit-reversed), and if `dual_plane == true`, the 2-bit `color_component_selector` (`0=R, 1=G, 2=B, 3=A`, LSB-first, not bit-reversed) sits **immediately below `extra_cem_bits`** at `bits[128 - weight_bits - extra_cem_bits - 2 .. 128 - weight_bits - extra_cem_bits - 1]`. Always check `ep_start + weight_bits + extra_cem_bits + ccs_bits <= 128` before subtracting from `128`.
- **Endpoint BISE Range Derivation** (*Data Size Determination*, v1.3 §23.22 / v1.4 §23.21): Count `remaining_bits = 128 - ep_start - weight_bits - extra_cem_bits - (dual ? 2 : 0)`. The endpoint ISE range is the **largest** range in `[4..20]` whose exact sequence bit count for `total_endpoint_vals` fits in `<= remaining_bits`. For general (heterogeneous multi-CEM) blocks, `total_endpoint_vals = Σ_{i=0..parts-1} (2 + 2 * (cem_i >> 2))` (reducing to `parts * (2 + 2 * (cem >> 2))` on homogeneous XUASTC LDR blocks), and subset `i`'s values sit sequentially at `endpoints[prefix_sum .. prefix_sum + (2 + 2 * (cem_i >> 2)) - 1]` where `prefix_sum = Σ_{j < i} (2 + 2 * (cem_j >> 2))`.

### BISE Trit & Quint Interleaving (*Integer Sequence Encoding*, v1.3 §23.12 / v1.4 §23.12)
- **Exact BISE sequence bit count** (integer floor division — **not** `ceil(count / 5) * (5*b + 8)`!):
  ```
  ise_bits(count) = b * count + (t * 8 * count + 4) // 5 + (q * 7 * count + 2) // 3
  ```
- Unlike XUASTC's internal `decode_values()` (which packs all trit/quint codes first), **physical ASTC blocks interleave each value's `b` low bits with chunks of the shared trit/quint code**:
  - **Trit block (5 values → `5*b + 8` bits):** 5 trits `t0..t4` pack into 8-bit Khronos bit-packed code `T[7:0]` (not a base-3 integer — see [ASTC Physical Packing Guide](ASTC-Physical-Packing-Guide#66-canonical-5-trit--8-bit-and-3-quint--7-bit-tables-gotcha)) split as `T[1:0]` after `m0`, `T[3:2]` after `m1`, `T[4]` after `m2`, `T[6:5]` after `m3`, `T[7]` after `m4`.
  - **Quint block (3 values → `3*b + 7` bits):** 3 quints `q0..q2` pack into 7-bit Khronos bit-packed code `Q[6:0]` (not a base-5 integer) split as `Q[2:0]` after `m0`, `Q[4:3]` after `m1`, `Q[6:5]` after `m2`.
  - **Partial trailing group (`r < 5` trits or `r < 3` quints):** Read/write only the first `r` values and their interleaved `T`/`Q` chunks (`ceil(8*r/5)` or `ceil(7*r/3)` bits); **zero-fill** all unread high bits of `T[7:0]` or `Q[6:0]`.
  - **Value assembly:** `ise_val = (trit_or_quint << b) | m` (always `< get_ise_levels(range)`).
- **16-byte `.astc` file header & scan order:** magic `0x13 0xAB 0xA1 0x5C`, `block_w`, `block_h`, `block_z=1`, 24-bit LE `width`, 24-bit LE `height`, 24-bit LE `depth=1`, followed by `ceil(w/bw) * ceil(h/bh)` 16-byte blocks in row-major **top-to-bottom** raster order (and texels within each block are top-to-bottom, no Y-flip).

---

## 2. Endpoint & Weight Unquantization (`m_ISE_to_val`)

> **Important for XUASTC Stage 3:** Both endpoint unquantization (`[0..255]`) and weight unquantization (`[0..64]`) are used **inside the XUASTC bitstream decoder itself** (for `convert_endpoints_across_cems()`, `g_quantize_tables_preserve2`, `m_ISE_to_rank` / `m_rank_to_ISE`, `get_max_span_len()`, and DCT `m_val_to_ise`), not only when decoding `.astc` blocks to PNG pixels. Complete `(B, C)` tables are included in [ASTC Physical Packing Guide](ASTC-Physical-Packing-Guide#8-companion-reference-khronos-unquantization--decode-gotchas).

- **Pure-bit ranges (`b` bits, no trit/quint):**
  - Endpoints (*Color Endpoint Unquantization*, v1.3 §23.13 / v1.4 §23.13; `8, 16, 32, 64, 128, 256` levels → `b = 3..8`): replicate `b` bits from MSB down to fill 8 bits (e.g., 3-bit `abc` → `abcabcab`).
  - Weights (*Weight Unquantization*, v1.3 §23.17 / v1.4 §23.16; `2, 4, 8, 16, 32` levels → `b = 1..5`): replicate `b` bits from MSB down to fill **6 bits** `[0..63]`, then apply the weight step-up below. *(Note: Khronos DFS v1.3 §23.17 / v1.4 §23.16 prose contains a known typo saying "5-bit value" — pure-bit weights genuinely replicate to **6 bits** `[0..63]`.)*
- **Zero-bit trit/quint weight ranges (`b == 0`, no `A/B/C/D` formula):**
  - Weight range `1` (3 levels, `b=0, t=1`): `{0, 32, 63}` → **`{0, 32, 64}`** after step-up.
  - Weight range `3` (5 levels, `b=0, q=1`): `{0, 16, 32, 47, 63}` → **`{0, 16, 32, 48, 64}`** after step-up.
- **Trit/Quint ranges with `b >= 1`** (Khronos *Color Endpoint Unquantization* v1.3 §23.13 Table 158 / v1.4 §23.13 Table 172 and *Weight Unquantization* v1.3 §23.17 Tables 167–168 / v1.4 §23.16 Tables 181–182):
  - **Endpoints** (ranges `4, 6, 7, 9, 10, 12, 13, 15, 16, 18, 19`; 9-bit `A = (m & 1) ? 0x1FF : 0`):
    ```
    u = (A & 0x80) | ((((D * C + B) ^ A) & 0x1FF) >> 2)
    ```
  - **Weights** (ranges `4, 6, 7, 9, 10`; 7-bit `A = (m & 1) ? 0x7F : 0`):
    ```
    v = (A & 0x20) | ((((D * C + B) ^ A) & 0x7F) >> 2)
    ```
- **Weight Step-Up to `[0..64]` (Critical Pitfall!):** After computing the 6-bit unquantized weight `v in [0..63]` (for **all** weight ISE ranges `0..11`), ASTC maps `[0..63]` onto `[0..64]` via:
  ```
  if v > 32: v = v + 1
  ```
  Omitting this step biases every weight above 32 by `-1` and breaks both ASTC decode and XUASTC DCT!

---

## 3. Partition Selection (`hash52` & Small-Block Shift)

For 2-subset and 3-subset blocks (*Partition Pattern Generation*, v1.3 §23.21 / v1.4 §23.20), each texel `(x, y)` in a `(block_width, block_height)` block gets its subset index `0..parts-1` from `select_partition(partition_id, x, y, parts, small_block)`:

1. **Small-Block Rule (Critical Pitfall!):**
   ```
   small_block = (block_width * block_height) < 31
   if small_block:
       x = x << 1
       y = y << 1
   ```
   Applies to **`4x4` (16), `5x4` (20), `5x5` (25), and `6x5` (30)** — and does **not** apply to `6x6` (36) or larger!
2. **Hash Function (`hash52`) on `seed = partition_id + (parts - 1) * 1024`** (all 32-bit unsigned wrapping arithmetic):
   ```
   p = seed ^ (seed >> 15)
   p = p - (p << 17)
   p = p + (p << 7)
   p = p + (p << 4)
   p = p ^ (p >> 5)
   p = p + (p << 16)
   p = p ^ (p >> 7)
   p = p ^ (p >> 3)
   p = p ^ (p << 6)
   p = p ^ (p >> 17)
   ```
3. **Nibble extraction, squaring, and shifts from unhashed `seed`:**
   - Let `rnum = p` (the **full 32-bit `hash52(seed)` output**).
   - Extract 4-bit nibbles from `rnum`: `seed1 = rnum & 0xF`, `seed2 = (rnum >> 4) & 0xF`, ..., `seed8 = (rnum >> 28) & 0xF` (and for 3D only, `seed9 = (rnum >> 18) & 0xF`, `seed10 = (rnum >> 22) & 0xF`, `seed11 = (rnum >> 26) & 0xF`, `seed12 = ((rnum >> 30) | (rnum << 2)) & 0xF` — these multiply `z = 0` and drop out in 2D!), then **square each as `uint8_t`** (`seed_i = (seed_i * seed_i) & 0xFF`).
   - Compute shifts from **unhashed `seed`** (NOT `rnum`!):
     ```
     shA = (seed & 2) ? 4 : 5
     shB = (parts == 3) ? 6 : 5
     sh1 = (seed & 1) ? shA : shB
     sh2 = (seed & 1) ? shB : shA
     ```
   - Right-shift odd nibbles by `sh1` and even nibbles by `sh2` (`seed1 >>= sh1; seed2 >>= sh2; seed3 >>= sh1; seed4 >>= sh2; seed5 >>= sh1; seed6 >>= sh2`), evaluate the 6-bit (`& 0x3F`) 2D plane equations:
     ```
     a = (seed1 * x + seed2 * y + (rnum >> 14)) & 0x3F
     b = (seed3 * x + seed4 * y + (rnum >> 10)) & 0x3F
     c = (parts == 3) ? ((seed5 * x + seed6 * y + (rnum >> 6)) & 0x3F) : 0
     ```
     and pick the **lowest** subset index achieving the maximum (`if a >= b && a >= c: 0; else if b >= c: 1; else: 2`).

---

## 4. Bilinear Weight-Grid Infill & Dual-Plane CCS

For every texel `(x, y)` (*Weight Infill*, v1.3 §23.18 / v1.4 §23.17):

1. Compute integer scale factors (for 2D):
   ```
   ds = (1024 + (block_width  >> 1)) / (block_width  - 1)
   dt = (1024 + (block_height >> 1)) / (block_height - 1)
   ```
2. For each texel `(x, y)`:
   ```
   cs = ds * x;  ct = dt * y
   gs = (cs * (gw - 1) + 32) >> 6      // 4 fractional bits
   gt = (ct * (gh - 1) + 32) >> 6
   js = gs >> 4;  fs = gs & 15
   jt = gt >> 4;  ft = gt & 15
   ```
3. Compute the 4 integer bilinear weights `w00..w11` (summing to 16; written to avoid unsigned underflow!):
   ```
   w11 = (fs * ft + 8) >> 4
   w10 = ft - w11
   w01 = fs - w11
   w00 = 16 + w11 - fs - ft
   ```
4. Pair the 4 unquantized grid weights with their exact weights using bounds-safe neighbor indices `js1 = min(js + 1, gw - 1)` and `jt1 = min(jt + 1, gh - 1)` (whenever `js == gw - 1` or `jt == gh - 1`, the corresponding weights on the clamped samples are guaranteed to be `0`, so clamping — or skipping zero-weight terms — gives the identical result without reading out of bounds):
   - `p00` at `(js,  jt )` ↔ `w00`
   - `p01` at `(js1, jt )` ↔ `w01 = fs - w11`
   - `p10` at `(js,  jt1)` ↔ `w10 = ft - w11`
   - `p11` at `(js1, jt1)` ↔ `w11`
   ```
   w = (p00 * w00 + p01 * w01 + p10 * w10 + p11 * w11 + 8) >> 4
   ```
5. **Dual-Plane Weight Indexing:** In `log_astc_block.weights[]` (and the physical weight stream), planes are interleaved: grid position `(gx, gy)` plane `p in {0, 1}` is at index `(gy * gw + gx) * 2 + p`. Upsample plane `0` and plane `1` independently; channel `c in {0=R, 1=G, 2=B, 3=A}` uses **plane 1** if `dual_plane && c == color_component_selector`, else **plane 0**.

---

## 5. LDR Color Endpoint Modes (8 CEMs) & Interpolation

All 8 XUASTC LDR CEMs (*LDR Endpoint Decoding*, v1.3 §23.14 / v1.4 §23.14.1, Table 173) take unquantized 8-bit endpoint values `v0..v_{N-1}` (`N = 2 + 2*(cem >> 2)`) and produce two 8-bit RGBA endpoints `e0, e1`:

| CEM | Name | Vals | Summary |
|---|---|---|---|
| `0` | LDR Luminance Direct | 2 | `e0 = (v0,v0,v0,255)`, `e1 = (v1,v1,v1,255)` |
| `4` | LDR Luma+Alpha Direct | 4 | `e0 = (v0,v0,v0,v2)`, `e1 = (v1,v1,v1,v3)` |
| `6` | LDR RGB Base+Scale | 4 | `e0 = (v0*v3>>8, v1*v3>>8, v2*v3>>8, 255)`, `e1 = (v0,v1,v2,255)` |
| `8` | LDR RGB Direct | 6 | `(v0,v2,v4)` & `(v1,v3,v5)` + blue contraction if `s1 < s0` (swap + `blue_contract`), `A = 255` |
| `9` | LDR RGB Base+Offset | 6 | `bit_transfer_signed` on `(v1,v0)`, `(v3,v2)`, `(v5,v4)`; blue contraction if `v1+v3+v5 < 0`; **clamp to `[0, 255]`**, `A = 255` |
| `10` | LDR RGB Base+Scale + 2A | 6 | Same RGB as CEM 6; `e0.a = v4`, `e1.a = v5` |
| `12` | LDR RGBA Direct | 8 | Same RGB as CEM 8; `e0.a = v6`, `e1.a = v7` (alpha swaps too when `s1 < s0`) |
| `13` | LDR RGBA Base+Offset | 8 | Same RGB as CEM 9; `bit_transfer_signed(v7, v6)` for alpha (swaps if RGB sum `< 0`); **clamp all 4 channels to `[0, 255]`** |

*(See [XUASTC LDR - Endpoint Conversion for DPCM Prediction](XUASTC-LDR-Endpoint-Conversion-for-DPCM-Prediction) for the full `decode_endpoints()` table across all CEMs; the two tricky helpers and swap/clamp rules for CEMs `8, 9, 12, 13` are summarized inline below so Stage 2 is self-contained.)*

```text
// Signed bit-transfer helper (CEM 9, 13): modifies signed delta 'a' and base 'b' in-place
function bit_transfer_signed(inout a: i32, inout b: i32):
  b = (b >> 1) | (a & 0x80)
  a = (a >> 1) & 0x3F
  if (a & 0x20) != 0: a -= 0x40              // sign-extend 6-bit delta to [-32, +31]

// Blue contraction helper (CEM 8, 9, 12, 13): signed arithmetic >> 1 on R and G toward B
// (Do NOT replace >> 1 with integer / 2 or unsigned >>>: negative sums like -1 must yield -1, not 0!)
function blue_contract(r: i32, g: i32, b: i32, a: i32) -> (i32, i32, i32, i32):
  return ((r + b) >> 1, (g + b) >> 1, b, a)

// CEM 8 (a0=a1=255) & CEM 12 (a0=v6, a1=v7):
  if (v1 + v3 + v5) >= (v0 + v2 + v4):
    e0 = (v0, v2, v4, a0);                    e1 = (v1, v3, v5, a1)
  else:
    e0 = blue_contract(v1, v3, v5, a1);       e1 = blue_contract(v0, v2, v4, a0)

// CEM 9 (a0=255, a1=0) & CEM 13 (bit_transfer_signed(v7, v6); a0=v6, a1=v7):
// Keep all intermediate sums in signed i32 (v0+v1 etc. can be down to -32 or > 255 before clamping!)
  bit_transfer_signed(v1, v0); bit_transfer_signed(v3, v2); bit_transfer_signed(v5, v4)
  if (v1 + v3 + v5) >= 0:
    e0 = (v0, v2, v4, a0);                    e1 = (v0+v1, v2+v3, v4+v5, a0+a1)
  else:
    e0 = blue_contract(v0+v1, v2+v3, v4+v5, a0+a1);  e1 = blue_contract(v0, v2, v4, a0)
  clamp every channel of e0 and e1 to [0, 255] AFTER blue contraction!
```

### Endpoint Interpolation (Linear `decode_unorm8` vs. sRGB)
For each texel channel `c in {R, G, B, A}` with endpoints `le, he in [0..255]` and upsampled weight `w in [0..64]`:

```
// 16-bit endpoint expansion:
// Linear (LDR8 / Khronos decode_unorm8): c0 = (le << 8) | le;    c1 = (he << 8) | he
// sRGB   (SRGB8 / Khronos DFS v1.4):     c0 = (le << 8) | 0x80;  c1 = (he << 8) | 0x80

interp16 = (c0 * (64 - w) + c1 * w + 32) >> 6
out8     = interp16 >> 8
```

> **Profile Notes (sRGB Alpha & Linear `decode_unorm8`):**
> - **sRGB mode (`srgb == true`):** Older Khronos DFS v1.3 §23.19 specified `(a << 8) | a` for Alpha in sRGB mode, whereas **Khronos DFS v1.4 §23.18.1** (*Weight Application*, plus GPU hardware & the reference decoders in `corpus/`) expands **all 4 channels including Alpha** as `(c << 8) | 0x80` and takes `interp16 >> 8`. (Equivalently, `(a << 8) | 0x80` followed by `>> 8` is mathematically identical for all `le, he in [0..255], w in [0..64]` to `(a << 8) | a` followed by rounded UNORM16→UNORM8 `(interp16 * 255 + 32768) / 65535`!)
> - **Linear mode (`srgb == false`):** Uses Khronos **`decode_unorm8`** — expand all 4 channels as `(c << 8) | c` and take the high byte **`interp16 >> 8`** (NOT `decode_float16` and NOT `(interp16 * 255 + 32768) / 65535`).

---

## 6. LDR Void-Extent (Solid Color) Blocks

Detected when `bits[8:0] == 0x1FC` (*Void-Extent Blocks*, v1.3 §23.23 / v1.4 §23.22):
- `bit 9 == 0` → **LDR** void-extent (`bit 9 == 1` is HDR, invalid in XUASTC LDR).
- `bits[11:10]` MUST be `0b11` (reserved ones).
- `bits[63:12]` hold four 13-bit extent coordinates `(min_s, max_s, min_t, max_t)`: either all 52 bits are `1` (`0x1FFF` each, "no extent", always written by XUASTC LDR) or `min_s < max_s && min_t < max_t`. Valid non-`0x1FFF` extent coordinates are purely a Khronos ASTC §23.23 hardware filtering hint and do not mask or alter the decoded RGBA8 texels of the block.
- `bits[64..127]` hold four little-endian `uint16_t` RGBA color values `(R16, G16, B16, A16)`. When packing an 8-bit `SOLID` channel `v` into an LDR void-extent block, store `v | (v << 8)`.
- **LDR8 & SRGB8 output:** every texel in the block gets `(R16 >> 8, G16 >> 8, B16 >> 8, A16 >> 8)`.

---

## 7. Physical ASTC Unpacker Validation Checklist

When implementing a physical 128-bit ASTC block unpacker or standalone `.astc` → RGBA8 decoder (including general Khronos ASTC error-block compliance), validate every block against all five rules below:

- **Void-extent validity:** Require `bits[11:10] == 0b11`, `bit 9 == 0` (LDR), and either all four 13-bit extents `== 0x1FFF` ("no extent") or `min_s < max_s && min_t < max_t`.
- **Bit budget (no unsigned underflow):** Verify `ep_start + weight_bits + extra_cem_bits + ccs_bits <= 128` *before* subtracting from `128`, and verify that the derived endpoint ISE range fits in `4..20` (`total_endpoint_vals <= 18`).
- **High-bit ordering:** Extract `extra_cem_bits` immediately below the bit-reversed weights (`bits[128 - weight_bits - extra_cem_bits .. 128 - weight_bits - 1]`) and 2-bit `CCS` immediately below `extra_cem_bits` (`bits[128 - weight_bits - extra_cem_bits - 2 .. 128 - weight_bits - extra_cem_bits - 1]`), both LSB-first (not bit-reversed) — noting that `extra_cem_bits == 0` on 100% of valid XUASTC LDR blocks.
- **Grid & partition bounds:** Verify `2 <= gw <= bw`, `2 <= gh <= bh`, `total_weights = (dual_plane ? 2 : 1) * gw * gh <= 64`, `weight_bits in [24, 96]`, `num_partitions in [1, 3]` for XUASTC LDR (or `1..4` general, with `!(dual_plane && num_partitions == 4)`), `partition_id < 1024`, and logical `partition_id == 0` when `num_partitions == 1` (physical 1-partition blocks have no `partition_id` field — bits `13..16` are `CEM`).
- **Full-ASTC gotchas when supporting standalone `.astc` files:**
  - **4-partition blocks (NOT supported by XUASTC LDR):** XUASTC LDR supports **1–3 subsets/partitions only** (4-subset blocks never occur in XUASTC LDR). The 2–3 subset `select_partition()` formula in §3 intentionally omits the 4th plane (`seed7, seed8`, `d = (seed7*x + seed8*y + (rnum >> 2)) & 0x3F`) needed for full-ASTC 4-partition blocks, so standalone `.astc` decoders must explicitly reject `num_partitions == 4` cleanly with an error unless they implement the 4th plane too.
  - **256-level endpoint ISE (`range 20`):** Always store `levels` (`2..256`) in **`u16` / `uint16_t` / `usize` — never `u8`** (where `256` silently truncates to `0`!).
  - **HDR & non-XUASTC CEM rejection:** Reject HDR CEMs (`2, 3, 7, 11, 14, 15`) and HDR void-extent blocks (`bit 9 == 1`) with an error — and if rendering a Khronos error block, output opaque magenta `(255, 0, 255, 255)` rather than opaque black `(0, 0, 0, 255)`. For standalone physical `.astc` decoding, also reject non-XUASTC LDR CEMs `1` (`LDR Luminance Base+Offset`) and `5` (`LDR Luma+Alpha Base+Offset`) — plus non-standard `(bw, bh)` outside the 14 legal ASTC 2D block sizes — cleanly with an error unless you explicitly implement them (never panic/abort on valid physical `.astc` blocks), and use checked 64-bit arithmetic when validating `16 + blocks_x * blocks_y * 16` against the `.astc` file size.

---

## 8. Stage 2 ASTC Self-Check Hashes (FNV-1a 64-Bit)

Before decoding your first `.astc` file, verify your core ASTC tables and functions with **FNV-1a 64-bit** (offset basis `0xCBF29CE484222325`, prime `0x100000001B3`, hashing one `u8` at a time via `h = ((h ^ byte) * 0x100000001B3) mod 2^64`). Every hash below matches the reference decoders bit-for-bit:

| Component | Exact Byte Stream Hashed | Length | Expected FNV-1a 64-Bit |
|---|---|---:|---|
| Endpoint `m_ISE_to_val` | `for r in 4..=20: for q in 0..levels(r): emit u8(unquant_ep(r, q))` | `1,192` | **`0x31AA5F4ABC406033`** (sum `151,980`) |
| Weight `m_ISE_to_val` | `for r in 0..=11: for q in 0..levels(r): emit u8(unquant_wt(r, q))` *(after `v > 32 ? v+1 : v`)* | `142` | **`0x8EEE4A50AF216699`** (sum `4,544`) |
| Endpoint `m_val_to_ise` | `for r in 4..=20: for v in 0..=255: emit u8(val_to_ise[r][v])` *(lowest-ISE tie-break)* | `4,352` | **`0xF6AD05C9574C83BE`** |
| Weight `m_val_to_ise` | `for r in 0..=11: for v in 0..=64: emit u8(val_to_ise[r][v])` *(lowest-ISE tie-break)* | `780` | **`0xC5D220345FE98248`** |
| Endpoint `m_rank_to_ISE` | `for r in 4..=20: for rank in 0..levels(r): emit u8(rank_to_ISE[r][rank])` | `1,192` | **`0x4E54CEA0C3C88497`** |
| Weight `m_rank_to_ISE` | `for r in 0..=11: for rank in 0..levels(r): emit u8(rank_to_ISE[r][rank])` | `142` | **`0x2B4233AA34F888E5`** |
| Canonical `trit_enc[243]` | `for idx in 0..243` (`t0 + 3*t1 + 9*t2 + 27*t3 + 81*t4`): emit lowest matching `T` | `243` | **`0x73A53CB1E4F65CF8`** (`[0]=0, [1]=1, [242]=126`) |
| Canonical `quint_enc[125]` | `for idx in 0..125` (`q0 + 5*q1 + 25*q2`): emit lowest matching `Q` | `125` | **`0xA008DCC123718C22`** (`[0]=0, [1]=1, [124]=7`) |
| 11-bit Block Mode (`0..2047`) | For `m in 0..2048`: emit `[u8(gw), u8(gh), u8(w_range), u8(dual)]` (`dual ∈ {0, 1}`, valid: `1,872`), `[0xFF,0,0,0]` (void-extent `(m & 0x1FF) == 0x1FC`: `4`), or `[0,0,0,0]` (reserved: `172`) | `8,192` | **`0x9C89023743149AF5`** |
| `select_partition` `4×4`, 2 subsets | `for pid in 0..1024: for y in 0..4: for x in 0..4: emit u8(part)` (`small_block = true`) | `16,384` | **`0x36C61C9E7A08EFF9`** |
| `select_partition` `4×4`, 3 subsets | `for pid in 0..1024: for y in 0..4: for x in 0..4: emit u8(part)` (`small_block = true`) | `16,384` | **`0x92FA63D7E7747AFA`** |
| `select_partition` `6×6`, 2 subsets | `for pid in 0..1024: for y in 0..6: for x in 0..6: emit u8(part)` (`small_block = false`) | `36,864` | **`0x05A316E0AD2FEBE2`** |
| `select_partition` `6×6`, 3 subsets | `for pid in 0..1024: for y in 0..6: for x in 0..6: emit u8(part)` (`small_block = false`) | `36,864` | **`0x548819D008CB8D44`** |

Matching all 13 hashes above verifies that your BISE tables, unquantization (`m_ISE_to_val`), quantization (`m_val_to_ise`), rank maps (`m_rank_to_ISE`), 11-bit block modes, and checked partition-selector footprints (`4×4` & `6×6`, `hash52` + `small_block` + `seed & 1`/`seed & 2`) match the normative tables and formulas before you run `python verify.py <out_dir> --astc-unit --strict` (which then exercises full physical BISE interleaving, CEM endpoint decoding, bilinear weight infill, and sRGB/linear pixel interpolation). *(Note: these Stage 2 hashes — and the Appendix 1–3, endpoint-conversion, `g_prior_weights[94]` [`0x0C1BFD9549D99B63`], and DCT/IDCT table hashes — use standard 64-bit FNV-1a offset basis `0xCBF29CE484222325`, whereas the Gate 2 primed model-state hash [`0xAD08C07FA7083F41`] in [XUASTC LDR - Stripes](XUASTC-LDR-Stripes) intentionally uses the 19-digit offset basis `1469598103934665603` / `0x14650FB0739D0383`.)*
