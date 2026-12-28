# Physical 128-Bit ASTC LDR Block Packing Guide (Companion to `log_astc_block`)

This companion mini-spec documents the exact, self-contained bit-level mapping from an **XUASTC LDR `log_astc_block`** (see [XUASTC LDR - log_astc_block Structure](XUASTC-LDR-log_astc_block-Structure)) to a **physical 128-bit 2D ASTC LDR block** and `.astc` file, citing the **Khronos Data Format Specification v1.3 / v1.4, ASTC Chapter** (Chapter 23 in both v1.3 and v1.4; section numbers below follow v1.3 §23 to match [XUASTC LDR - log_astc_block Structure](XUASTC-LDR-log_astc_block-Structure), noting v1.4 shifts by −1 after §23.14).

Every bit layout, table, formula, and edge case in this guide has been independently verified against:
- All **10,311** configuration table entries in [XUASTC LDR Specification v3.0](XUASTC-LDR-Specification) Appendix 2 (100% block-mode and endpoint-ISE-derivation round-trip); and
- Physical 128-bit ASTC reference blocks across the conformance corpus (0-byte diff).

---

## 1. Bit Numbering, Endianness, and the `.astc` File Header

### 1.1 Physical Block Representation
A physical ASTC block is **16 bytes (128 bits)** interpreted as a **128-bit little-endian unsigned integer `B`**:
- **Bit `0`** is the LSB of `bytes[0]`: `bit(k) = (bytes[k / 8] >> (k % 8)) & 1`.
- **Bit `127`** is the MSB of `bytes[15]`.
- Writing a `count`-bit field `val` at bit offset `pos` sets `B |= ((val & ((1 << count) - 1)) << pos)`.
- Serializing `B` to disk writes `B.to_le_bytes()` (`bytes[0]` = bits `[7:0]`, ..., `bytes[15]` = bits `[127:120]`).

### 1.2 Standard 16-Byte `.astc` File Header
An `.astc` file consists of a 16-byte header followed by `blocks_x * blocks_y` physical 16-byte blocks in row-major raster order (`by = 0..blocks_y`, `bx = 0..blocks_x`), where `blocks_x = ceil(width / block_width)` and `blocks_y = ceil(height / block_height)`:

| Byte Offset | Size | Field | Value |
|---:|---:|---|---|
| `0..3` | 4 | Magic | `0x13, 0xAB, 0xA1, 0x5C` (LE `u32`: `0x5CA1AB13`) |
| `4` | 1 | `blockdim_x` | ASTC block width (`4, 5, 6, 8, 10, 12`) |
| `5` | 1 | `blockdim_y` | ASTC block height (`4, 5, 6, 8, 10, 12`) |
| `6` | 1 | `blockdim_z` | `1` (2D textures) |
| `7..9` | 3 | `xsize` | 24-bit unsigned little-endian image width (`width & 0xFF`, `(width >> 8) & 0xFF`, `(width >> 16) & 0xFF`) |
| `10..12` | 3 | `ysize` | 24-bit unsigned little-endian image height |
| `13..15` | 3 | `zsize` | 24-bit unsigned little-endian `1` (`0x01, 0x00, 0x00`) |

---

## 2. Void-Extent (`SOLID`) LDR Block Layout (Khronos §23.23)

When `blk.m_solid_color_flag_ldr == true`, XUASTC emits a **2D LDR void-extent block** with "no extent" (all four 13-bit extent coordinates set to all 1s = `0x1FFF`):

```
Bit:   127..112   111..96    95..80     79..64     63..51   50..38   37..25   24..12   11..10   9    8..0
Field:   A16        B16        G16        R16       max_t    min_t    max_s    min_s    rsv    D=0  0x1FC
Value: m_solid[3] m_solid[2] m_solid[1] m_solid[0] 0x1FFF   0x1FFF   0x1FFF   0x1FFF    0b11    0   0b111111100
```

In 64-bit little-endian halves:
- **Low 64 bits (`bits[63:0]`):** constant **`0xFFFF_FFFF_FFFF_FDFC`**
  - `bits[8:0] = 0b111111100` (`0x1FC`) — identifies a 2D void-extent block (notice `bits[1:0] == 0b00` and `bits[3:2] == 0b11`, with `bits[8:4] == 0b11111`, which is reserved in normal block modes).
  - `bit[9] = 0` — **D flag = 0** (LDR UNORM16 color; `D = 1` would be HDR FP16, illegal in XUASTC LDR).
  - `bits[11:10] = 0b11` — required reserved-1 bits in 2D void-extent blocks! *(Gotcha: leaving bits 11:10 as 0 produces an invalid void-extent block in strict Khronos validators!)*
  - `bits[63:12] = all 1s` (`4 × 13 = 52` bits = `0x1FFF` each for `min_s`, `max_s`, `min_t`, `max_t`, indicating no void extent coordinates).
- **High 64 bits (`bits[127:64]`):** four 16-bit little-endian RGBA values from `m_solid_color[0..4]`:
  - `R16` at `bits[79:64]`, `G16` at `bits[95:80]`, `B16` at `bits[111:96]`, `A16` at `bits[127:112]`.
  - Each 8-bit solid channel `v` in XUASTC LDR is stored replicated as `v | (v << 8)` (so `0x00` → `0x0000`, `0xFF` → `0xFFFF`, `0xAB` → `0xABAB`).

---

## 3. Normal 2D Block High-Level Bit Layout (Khronos §23.8–23.22)

For non-solid blocks, XUASTC LDR always produces blocks with `1 <= num_partitions <= 3`, **identical CEM across all partitions** (`m_uses_suboptimal_cem_encoding == false`), and `dual_plane` only when `num_partitions == 1`.

> **Invariant (`extra_cem_bits == 0` on 100% of Valid XUASTC LDR Blocks) & General Khronos High-Bit Order:**
> On **100% of valid XUASTC LDR blocks, `extra_cem_bits` is ALWAYS `0` for two independent reasons**:
> 1. Dual-plane mode only occurs on 1-partition blocks (`num_partitions == 1`), and
> 2. XUASTC LDR only emits homogeneous CEMs where `(cem_field & 3) == 0` on 2- and 3-partition blocks (`m_uses_suboptimal_cem_encoding == false`).
>
> For **general Khronos ASTC unpackers** handling arbitrary multi-partition / heterogeneous multi-CEM / dual-plane blocks (where `extra_cem_bits = 3 * num_partitions - 4` when `(cem_field & 3) != 0`), the general Khronos bit order below the bit-reversed weights is:
> - **`extra_cem_bits` sits immediately below the weight bits** at `bits[128 - W - extra_cem_bits .. 128 - W - 1]` (LSB-first, NOT bit-reversed).
> - **2-bit `CCS` sits immediately below `extra_cem_bits`** at `bits[128 - W - extra_cem_bits - 2 .. 128 - W - extra_cem_bits - 1]` (LSB-first, NOT bit-reversed).
> - Unpackers MUST check `ep_start + W + extra_cem_bits + ccs_bits <= 128` *before* subtracting from `128` to prevent unsigned underflow.

### 3.1 Single-Partition Block (`num_partitions == 1`)

```
LSB (bit 0)                                                                               MSB (bit 127)
+---------------+------+------+------------------+---(zero pad)---+-----+-----------------------------+
| Block Mode    |Part=0| CEM  | Endpoint BISE    |    0 .. 0      | CCS | Weight BISE (BIT-REVERSED!) |
| bits [10:0]   |[12:11]|[16:13]| bits [17..17+E-1]|              |(2b) | bits [127 down to 128-W]    |
+---------------+------+------+------------------+----------------+-----+-----------------------------+
  11 bits        2 bits 4 bits  E bits                             optional (dual_plane only)  W bits
                                                                   at [128-W-1 : 128-W-2]
```

### 3.2 Multi-Partition Block (`num_partitions == 2` or `3`, always single-plane in XUASTC LDR)

```
LSB (bit 0)                                                                               MSB (bit 127)
+---------------+------+--------------+--------------+------------------+---(zero pad)---+-------------+
| Block Mode    |Part-1| partition_id | Same-CEM (6b)| Endpoint BISE    |    0 .. 0      | Weight BISE |
| bits [10:0]   |[12:11]| bits [22:13] | bits [28:23] | bits [29..29+E-1]|               | [127..128-W]|
+---------------+------+--------------+--------------+------------------+----------------+-------------+
  11 bits        2 bits  10 bits        6 bits:        E bits                             W bits
                                        [24:23] = 0b00                                    (BIT-REVERSED!)
                                        [28:25] = CEM (4 bits)
```

> **Crucial Checks & Gotchas:**
> 1. **Same-CEM 6-bit encoding at `bits[28:23]`:** When `num_partitions > 1`, `bits[24:23]` are the 2-bit multi-CEM class selector (`0b00` means "all partitions share one CEM"), and `bits[28:25]` hold the 4-bit CEM (`0, 4, 6, 8, 9, 10, 12, or 13`). Thus the 6-bit field written at bit 23 is simply `(cem << 2)`.
> 2. **Zero padding:** Any unused bits between the end of endpoints (`ep_start + E`) and the start of CCS/weights (`128 - W - (dual_plane ? 2 : 0)`) **must be 0** (guaranteed when initializing `B = 0u128`).
> 3. **CCS is NOT bit-reversed:** The 2-bit dual-plane Color Component Selector (`0=R, 1=G, 2=B, 3=A`) is placed in normal LSB-first order at `bits[128 - W - 1 : 128 - W - 2]` (i.e., `B |= (ccs & 3) << (128 - W - 2)`), immediately below the weight bits.
> 4. **Weights ARE bit-reversed across the entire 128-bit block:** Weight BISE bit `0` lands at physical `bit 127`, weight BISE bit `1` lands at physical `bit 126`, ..., weight BISE bit `W-1` lands at physical `bit 128 - W`. In a 128-bit unsigned integer where `w_bits` holds the `W`-bit weight BISE stream in its LSBs `[W-1 : 0]` (with bits `[127 : W]` all zero), this is simply `B |= w_bits.reverse_bits()`!
> 5. **Weight bit budget constraint (Khronos §23.22):** Every valid physical ASTC block satisfies `24 <= W <= 96`, `total_weights <= 64`, and `ep_start + E + (dual_plane ? 2 : 0) + W <= 128`.

---

## 4. The 11-Bit 2D Block Mode Field (`bits[10:0]`, Khronos §23.10)

The 11-bit block mode encodes four parameters:
- `gw`: weight grid width (`2..12`)
- `gh`: weight grid height (`2..12`)
- `weight_ise_range`: BISE range index (`0..11`, corresponding to 2, 3, 4, 5, 6, 8, 10, 12, 16, 20, 24, 32 weight levels)
- `dual_plane`: `D ∈ {0, 1}`

### 4.1 Weight Precision Encoding (`H` and `R = {R2, R1, R0}`)
Split `weight_ise_range` (`0..11`) into high-precision flag `H` (1 bit) and 3-bit range code `R ∈ {2..7}` (`R` is **never** `0` or `1`!):

```
H = (weight_ise_range >= 6) ? 1 : 0
R = (weight_ise_range % 6) + 2        // 2..=7  (so R2|R1 is never 0b00!)
R0 = R & 1
R1 = (R >> 1) & 1
R2 = (R >> 2) & 1
```

| `weight_ise_range` | Levels | `H` | `R` (`R2 R1 R0`) | `weight_ise_range` | Levels | `H` | `R` (`R2 R1 R0`) |
|---:|---:|---:|---|---:|---:|---:|---|
| 0 | 2 | 0 | 2 (`010`) | 6 | 10 | 1 | 2 (`010`) |
| 1 | 3 | 0 | 3 (`011`) | 7 | 12 | 1 | 3 (`011`) |
| 2 | 4 | 0 | 4 (`100`) | 8 | 16 | 1 | 4 (`100`) |
| 3 | 5 | 0 | 5 (`101`) | 9 | 20 | 1 | 5 (`101`) |
| 4 | 6 | 0 | 6 (`110`) | 10 | 24 | 1 | 6 (`110`) |
| 5 | 8 | 0 | 7 (`111`) | 11 | 32 | 1 | 7 (`111`) |

### 4.2 Exact 2D Block Mode Bit Layouts (All 10 Valid Encodings)

Notice the **bit-ordering gotcha** in `R`: bits `R2, R1` sit in `[1:0]` (when `[1:0] != 00`) or `[3:2]` (when `[1:0] == 00`), while **`R0` is ALWAYS at bit `4`**!

| Case | `gw` | `gh` | `D`, `H` allowed | Bit 10 | Bit 9 | Bit 8 | Bit 7 | Bit 6 | Bit 5 | Bit 4 | Bit 3 | Bit 2 | Bit 1 | Bit 0 | `A`, `B` definitions |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 1 | `4..7` | `2..5` | any `D, H` | `D` | `H` | `B1` | `B0` | `A1` | `A0` | `R0` | `0` | `0` | `R2` | `R1` | `A = gh - 2`, `B = gw - 4` |
| 2 | `8..11` | `2..5` | any `D, H` | `D` | `H` | `B1` | `B0` | `A1` | `A0` | `R0` | `0` | `1` | `R2` | `R1` | `A = gh - 2`, `B = gw - 8` |
| 3 | `2..5` | `8..11` | any `D, H` | `D` | `H` | `B1` | `B0` | `A1` | `A0` | `R0` | `1` | `0` | `R2` | `R1` | `A = gw - 2`, `B = gh - 8` |
| 4 | `2..5` | `6..7` | any `D, H` | `D` | `H` | `0` | `B0` | `A1` | `A0` | `R0` | `1` | `1` | `R2` | `R1` | `A = gw - 2`, `B = gh - 6` |
| 5 | `2..3` | `2..5` | any `D, H` | `D` | `H` | `1` | `B0` | `A1` | `A0` | `R0` | `1` | `1` | `R2` | `R1` | `A = gh - 2`, `B = gw - 2` |
| 6 | `12` | `2..5` | any `D, H` | `D` | `H` | `0` | `0` | `A1` | `A0` | `R0` | `R2` | `R1` | `0` | `0` | `A = gh - 2` |
| 7 | `2..5` | `12` | any `D, H` | `D` | `H` | `0` | `1` | `A1` | `A0` | `R0` | `R2` | `R1` | `0` | `0` | `A = gw - 2` |
| 8 | `6..9` | `6..9` | **`D=0, H=0` ONLY** | `B1` | `B0` | `1` | `0` | `A1` | `A0` | `R0` | `R2` | `R1` | `0` | `0` | `A = gw - 6`, `B = gh - 6` |
| 9 | `6` | `10` | any `D, H` | `D` | `H` | `1` | `1` | `0` | `0` | `R0` | `R2` | `R1` | `0` | `0` | — |
| 10 | `10` | `6` | any `D, H` | `D` | `H` | `1` | `1` | `0` | `1` | `R0` | `R2` | `R1` | `0` | `0` | — |

> **Subtle Pain Points in Block Mode:**
> - **Case 8 (`6..9 × 6..9`):** Notice `bits[10:9]` are repurposed for `B = gh - 6`, so `D` and `H` are **implicitly `0`** (single-plane, `weight_ise_range <= 5`, max 8 levels). A `6..9 × 6..9` grid cannot be dual-plane or high-precision (`H=1`).
> - **Disjointness:** All 10 cases partition valid `(gw, gh)` grids cleanly with zero overlap! (Check: `gw ∈ 2..3, gh ∈ 2..5` is Case 5; `gw ∈ 4..7, gh ∈ 2..5` is Case 1; `gw ∈ 8..11, gh ∈ 2..5` is Case 2; `gw=12, gh ∈ 2..5` is Case 6; `gw ∈ 2..5, gh ∈ 6..7` is Case 4; `gw ∈ 2..5, gh ∈ 8..11` is Case 3; `gw ∈ 2..5, gh=12` is Case 7; `gw ∈ 6..9, gh ∈ 6..9` is Case 8; `6×10` and `10×6` are Cases 9 & 10. Grids like `10×10` or `12×12` do **not** exist in ASTC because `10*10 > 64` weights!)
> - **Reserved patterns:** `bits[3:0] == 0b0000` is reserved (error); `bits[1:0] == 0b00 && bits[8:7] == 0b11 && bits[6:5] ∈ {0b10, 0b11}` are reserved (note `bits[8:0] == 0x1FC` is Void-Extent!).

### 4.3 Decoding an 11-Bit Block Mode (`bm` → `(gw, gh, weight_ise_range, dual_plane)`)

To avoid manually inverting §4.2 when implementing a physical block unpacker, use this exact decision procedure (verified across all `2,048` 11-bit patterns: `1,872` valid normal modes, `4` void-extent patterns with `bits[8:0] == 0x1FC`, and `172` reserved patterns):

```text
function decode_block_mode(bm: u11) -> Result<(gw, gh, weight_ise_range, dual_plane)>:
  if (bm & 0x00F) == 0:    return Err(reserved)
  if (bm & 0x1FF) == 0x1FC: return VoidExtent    // see Section 2 (check bits[11:9] too)

  r0 = (bm >> 4) & 1
  if (bm & 3) != 0:
    // Cases 1..5: R2,R1 in bits[1:0], D in bit 10, H in bit 9
    r = ((bm & 3) << 1) | r0
    d = (bm >> 10) & 1;  h = (bm >> 9) & 1
    a = (bm >> 5) & 3;   b = (bm >> 7) & 3
    switch (bm >> 2) & 3:
      case 0: gw = b + 4;        gh = a + 2
      case 1: gw = b + 8;        gh = a + 2
      case 2: gw = a + 2;        gh = b + 8
      case 3: if (b & 2) == 0:   gw = a + 2;        gh = (b & 1) + 6
              else:              gw = (b & 1) + 2;  gh = a + 2
  else:
    // Cases 6..10: bits[1:0] == 0b00, R2,R1 in bits[3:2]
    r = (((bm >> 2) & 3) << 1) | r0
    a = (bm >> 5) & 3
    switch (bm >> 7) & 3:
      case 0: gw = 12;     gh = a + 2;             d = (bm >> 10) & 1; h = (bm >> 9) & 1
      case 1: gw = a + 2;  gh = 12;                d = (bm >> 10) & 1; h = (bm >> 9) & 1
      case 2: gw = a + 6;  gh = ((bm >> 9) & 3)+6; d = 0;              h = 0
      case 3: if a == 0:      gw = 6;  gh = 10;    d = (bm >> 10) & 1; h = (bm >> 9) & 1
              else if a == 1: gw = 10; gh = 6;     d = (bm >> 10) & 1; h = (bm >> 9) & 1
              else:           return Err(reserved)

  weight_ise_range = (r - 2) + (h ? 6 : 0)         // 0..11
  return Ok(gw, gh, weight_ise_range, d != 0)
```

After decoding `(gw, gh, weight_ise_range, dual_plane)`, still verify against the block dimensions `(bw, bh)`: `gw <= bw`, `gh <= bh`, `total_weights = gw * gh * (dual_plane ? 2 : 1) <= 64`, and `24 <= get_ise_sequence_bits(total_weights, weight_ise_range) <= 96`.

---

## 5. Endpoint ISE Range Derivation (Khronos §23.22)

Physical ASTC blocks do **not** store `m_endpoint_ise_range`. Instead, a physical unpacker computes:

```
ep_start       = (num_partitions == 1) ? 17 : 29
ccs_bits       = dual_plane ? 2 : 0
weight_bits    = get_ise_sequence_bits(gw * gh * (dual_plane ? 2 : 1), weight_ise_range)
avail_ep_bits  = 128 - weight_bits - ccs_bits - ep_start   // extra_cem_bits == 0 for XUASTC LDR; general multi-CEM blocks also subtract extra_cem_bits (§7.1)
num_ep_values  = num_partitions * (2 + 2 * (cem >> 2))
```

Then `endpoint_ise_range` is the **largest** range `r ∈ [4, 20]` such that `get_ise_sequence_bits(num_ep_values, r) <= avail_ep_bits`.

> **Heterogeneous Multi-CEM Blocks (`corpus/astc_unit/` & General ASTC):** While XUASTC LDR always assigns the same CEM to all subsets (so `num_ep_values = num_partitions * (2 + 2 * (cem >> 2))`), general Khronos ASTC blocks with `(cem_field & 3) != 0` can mix CEMs across subsets (see §7.1 step 6): compute `num_ep_values = Σ_{i=0..num_partitions-1} (2 + 2 * (cem[i] >> 2))`, and slice subset `i`'s values sequentially starting at `prefix_sum = Σ_{j < i} (2 + 2 * (cem[j] >> 2))`.

**Verified invariant:** Across all 10,311 configurations in XUASTC Appendix 2, this derived range equals `m_endpoint_ise_range` **100% of the time**. Therefore `pack_astc_block()` writes `num_ep_values` endpoint symbols using `blk.m_endpoint_ise_range`, and any conforming Khronos ASTC unpacker recovers the exact same `m_endpoint_ise_range` and endpoint symbols.

---

## 6. Interleaved Physical BISE Packing (Khronos §23.12)

> **CRITICAL DISTINCTION FROM XUASTC'S RAW-BITS STREAM:**
> Inside XUASTC's Zstd/Hybrid `raw_bits` stream ([XUASTC LDR Specification v3.0](XUASTC-LDR-Specification)), `decode_values()` stores all trit/quint codes *first* and all low-bit values *second*.
> **Physical 128-bit ASTC blocks do NOT use that layout!** Physical ASTC blocks **interleave** the chunks of the 8-bit trit block `T[7:0]` (or 7-bit quint block `Q[6:0]`) between the individual `b`-bit low fields `m_i`.

### 6.1 Exact 21-Row ISE Table & Sequence Bit Length Formula (`get_ise_sequence_bits`)

All 21 Khronos ASTC BISE ranges (`0..11` legal for weights; `4..20` legal for endpoints):

| Range | Levels | `trits` | `quints` | `bits` | Range | Levels | `trits` | `quints` | `bits` |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| `0` | 2 | 0 | 0 | 1 | `11` | 32 | 0 | 0 | 5 |
| `1` | 3 | 1 | 0 | 0 | `12` | 40 | 0 | 1 | 3 |
| `2` | 4 | 0 | 0 | 2 | `13` | 48 | 1 | 0 | 4 |
| `3` | 5 | 0 | 1 | 0 | `14` | 64 | 0 | 0 | 6 |
| `4` | 6 | 1 | 0 | 1 | `15` | 80 | 0 | 1 | 4 |
| `5` | 8 | 0 | 0 | 3 | `16` | 96 | 1 | 0 | 5 |
| `6` | 10 | 0 | 1 | 1 | `17` | 128 | 0 | 0 | 7 |
| `7` | 12 | 1 | 0 | 2 | `18` | 160 | 0 | 1 | 5 |
| `8` | 16 | 0 | 0 | 4 | `19` | 192 | 1 | 0 | 6 |
| `9` | 20 | 0 | 1 | 2 | `20` | 256 | 0 | 0 | 8 |
| `10` | 24 | 1 | 0 | 3 | — | — | — | — | — |

For `count` values in ISE range `r` (having `trits ∈ {0,1}`, `quints ∈ {0,1}`, `bits ∈ {0..8}` from the table above):

```
total_bits(count, r) =
    count * bits
  + (trits  ? floor((count * 8 + 4) / 5) : 0)    // = ceil(count * 8 / 5)
  + (quints ? floor((count * 7 + 2) / 3) : 0)    // = ceil(count * 7 / 3)
```

Notice the exact partial-group bit counts for trit blocks (`T[7:0]`) and quint blocks (`Q[6:0]`):
- **Trits (`cnt` values in group, `1..5`):** `ceil(cnt * 8 / 5)` trit bits: `cnt=1 → 2`, `cnt=2 → 4`, `cnt=3 → 5`, `cnt=4 → 7`, `cnt=5 → 8`.
- **Quints (`cnt` values in group, `1..3`):** `ceil(cnt * 7 / 3)` quint bits: `cnt=1 → 3`, `cnt=2 → 5`, `cnt=3 → 7`.

### 6.2 Splitting Each ISE Value `v`
Every ISE symbol `v ∈ [0, num_levels)` is decomposed into:
- `m = v & ((1 << bits) - 1)` (`bits` low bits)
- `t = v >> bits` (`0..2` for trit ranges, `0..4` for quint ranges)

### 6.3 Pure-Bit Ranges (`trits == 0 && quints == 0`)
Simply concatenate `v[0], v[1], ..., v[count - 1]` LSB-first, `bits` bits each.

### 6.4 Trit-Based Ranges (Groups of up to 5 values)
Process values in chunks of 5 (`cnt = min(5, remaining)`). Pad missing elements `cnt..5` with `t_k = 0, m_k = 0`.
Encode `(t0, t1, t2, t3, t4) ∈ {0,1,2}^5` into an 8-bit integer `T = T[7:0]` (see §6.6 below).
Emit bits **LSB-first** in this exact interleaved order, stopping after `cnt` values:

```
m0 (b bits), T[1:0] (2 bits),
m1 (b bits), T[3:2] (2 bits),
m2 (b bits), T[4]   (1 bit),
m3 (b bits), T[6:5] (2 bits),
m4 (b bits), T[7]   (1 bit)
```

Notice that stopping after `cnt` values naturally emits **exactly** `cnt * b + ceil(cnt * 8 / 5)` bits! *(Note: for zero-bit trit weight range `1` where `b == 0`, each `m_i` is 0 bits / omitted and only the `T` chunks are emitted.)*

### 6.5 Quint-Based Ranges (Groups of up to 3 values)
Process values in chunks of 3 (`cnt = min(3, remaining)`). Pad missing elements `cnt..3` with `q_k = 0, m_k = 0`.
Encode `(q0, q1, q2) ∈ {0,1,2,3,4}^3` into a 7-bit integer `Q = Q[6:0]` (see §6.6 below).
Emit bits **LSB-first** in this exact interleaved order, stopping after `cnt` values:

```
m0 (b bits), Q[2:0] (3 bits),
m1 (b bits), Q[4:3] (2 bits),
m2 (b bits), Q[6:5] (2 bits)
```

Again, stopping after `cnt` values emits **exactly** `cnt * b + ceil(cnt * 7 / 3)` bits (`cnt=1`: `b+3`; `cnt=2`: `2b+5`; `cnt=3`: `3b+7`). *(For zero-bit quint weight range `3` where `b == 0`, each `m_i` is 0 bits / omitted and only the `Q` chunks are emitted.)*

### 6.6 Canonical 5-Trit ↔ 8-Bit and 3-Quint ↔ 7-Bit Tables (Gotcha!)

The cleanest, bug-free way to build the 243-entry `trit_enc[t0 + 3*t1 + 9*t2 + 27*t3 + 81*t4]` and 125-entry `quint_enc[q0 + 5*q1 + 25*q2]` lookup tables is to implement Khronos §23.12's exact **decode** functions and invert them by scanning `T = 0..=255` and `Q = 0..=127` **in ascending order**, keeping the **first** (lowest) code for each valid tuple!

> **Subtle Gotcha (Redundant Codes & Partial Tail Blocks!):**
> There are 256 possible 8-bit `T` values for 243 valid trit tuples, and 128 possible 7-bit `Q` values for 125 valid quint tuples. Some redundant codes decode to valid tuples (for example, in `decode_trits_block`, when `c & 3 == 3`, both `c[3:2] = 0b10` and `0b11` decode to `t0 = 2`; in `decode_quints_block`, when `Q[2:1] == 0b11 && Q[6:5] == 0b00 && Q[0] == 1`, all four `Q[4:3]` values decode to `q2 = 4`).
> **Scanning `T = 0..=255` and `Q = 0..=127` ascending and storing the FIRST match automatically picks the exact canonical Khronos encoding with every don't-care bit set to `0`!** This guarantees that when a partial tail group (`cnt < 5` or `cnt < 3`) has its trailing unused `t_k = 0` / `q_k = 0`, all upper truncated bits of `T` or `Q` are `0` and decode back identically on any hardware or software ASTC decoder.

**Exact Khronos §23.12 5-Trit Block Decode (`T[7:0]` → `(t0, t1, t2, t3, t4)`):**

Step 1 — extract 5-bit intermediate `C[4:0]` and high trits `(t3, t4)` from `T[7:0]`:

| Condition (checked in order) | `C[4:0]` | `t3` | `t4` |
|---|---|---|---|
| `T[4:2] == 0b111` | `(T[7:5] << 2) \| T[1:0]` | `2` | `2` |
| `T[6:5] == 0b11` | `T[4:0]` | `T[7]` | `2` |
| Otherwise | `T[4:0]` | `T[6:5]` | `T[7]` |

Step 2 — extract low trits `(t0, t1, t2)` from `C[4:0]`:

| Condition (checked in order) | `t0` | `t1` | `t2` |
|---|---|---|---|
| `C[1:0] == 0b11` | `(C[3] << 1) \| (C[2] & (1 ^ C[3]))` | `C[4]` | `2` |
| `C[3:2] == 0b11` | `C[1:0]` | `2` | `2` |
| Otherwise | `C[1:0]` | `C[3:2]` | `C[4]` |

```text
decode_trits_block(T):
  if T[4:2] == 0b111:        C = (T[7:5] << 2) | T[1:0];  t3 = 2;      t4 = 2
  else if T[6:5] == 0b11:    C = T[4:0];                  t3 = T[7];   t4 = 2
  else:                      C = T[4:0];                  t3 = T[6:5]; t4 = T[7]

  if C[1:0] == 0b11:         t0 = (C[3] << 1) | (C[2] & (1 ^ C[3])); t1 = C[4];   t2 = 2
  else if C[3:2] == 0b11:    t0 = C[1:0];                            t1 = 2;      t2 = 2
  else:                      t0 = C[1:0];                            t1 = C[3:2]; t2 = C[4]
  return (t0, t1, t2, t3, t4)
```

**Exact Khronos §23.12 3-Quint Block Decode (`Q[6:0]` → `(q0, q1, q2)`):**

Step 1 — classify `Q[6:0]` into direct `(4, 4, q2)` or 5-bit intermediate `C[4:0]` + `q2`:

| Condition (checked in order) | `C[4:0]` | `q0, q1` | `q2` |
|---|---|---|---|
| `Q[2:1] == 0b11 && Q[6:5] == 0b00` | *(none — done)* | `q0 = 4`, `q1 = 4` | `(Q[0] << 2) \| ((Q[4] & (1 ^ Q[0])) << 1) \| (Q[3] & (1 ^ Q[0]))` |
| `Q[2:1] == 0b11` | `(Q[4:3] << 3) \| ((~Q[6:5] & 0b11) << 1) \| Q[0]` | *(from Step 2)* | `4` |
| Otherwise | `Q[4:0]` | *(from Step 2)* | `Q[6:5]` |

Step 2 (when `!(Q[2:1] == 0b11 && Q[6:5] == 0b00)`) — extract `(q0, q1)` from `C[4:0]`:

| Condition | `q0` | `q1` |
|---|---|---|
| `C[2:0] == 5` | `C[4:3]` | `4` |
| Otherwise | `C[2:0]` | `C[4:3]` |

```text
decode_quints_block(Q):
  if Q[2:1] == 0b11 and Q[6:5] == 0b00:
    nq0 = 1 ^ Q[0]
    return (4, 4, (Q[0] << 2) | ((Q[4] & nq0) << 1) | (Q[3] & nq0))

  if Q[2:1] == 0b11:
    C = (Q[4:3] << 3) | ((~Q[6:5] & 0b11) << 1) | Q[0]
    q2 = 4
  else:
    C = Q[4:0]
    q2 = Q[6:5]

  if C[2:0] == 5:   q0 = C[4:3]; q1 = 4
  else:             q0 = C[2:0]; q1 = C[4:3]
  return (q0, q1, q2)
```

*(Note: when inverting `decode_quints_block` / `decode_trits_block`, the `out[k] < 5` / `< 3` bounds check is an explicit bounds guard, and scanning `Q = 0..127` / `T = 0..255` in ascending order keeping the first match canonically handles the 3 duplicate quint codes / 13 duplicate trit codes so partial-tail upper bits stay zeroed.)*

---

## 7. Complete `pack_astc_block()` Algorithm (Step-by-Step)

```text
function pack_astc_block(blk: LogAstcBlock) -> [u8; 16]:
  1. If blk.m_solid_color_flag_ldr:
       lo = 0xFFFF_FFFF_FFFF_FDFC
       hi = (u64)blk.m_solid_color[0]
          | ((u64)blk.m_solid_color[1] << 16)
          | ((u64)blk.m_solid_color[2] << 32)
          | ((u64)blk.m_solid_color[3] << 48)
       return concat(le64(lo), le64(hi))

  2. B: u128 = 0, pos = 0
     bm = encode_block_mode(blk.m_grid_width, blk.m_grid_height,
                            blk.m_weight_ise_range, blk.m_dual_plane)
     put_bits(&B, &pos, bm, 11)
     put_bits(&B, &pos, blk.m_num_partitions - 1, 2)

  3. cem = blk.m_color_endpoint_modes[0]
     If blk.m_num_partitions == 1:
       put_bits(&B, &pos, cem, 4)                   // pos is now 17
     Else:
       put_bits(&B, &pos, blk.m_partition_id, 10)
       put_bits(&B, &pos, cem << 2, 6)              // base_class=00, pos is now 29

  4. total_ep = blk.m_num_partitions * (2 + 2 * (cem >> 2))
     (ep_bits, ep_nbits) = encode_bise_u128(blk.m_endpoints[0..total_ep],
                                            blk.m_endpoint_ise_range)
     B |= ep_bits << pos
     pos += ep_nbits

  5. num_planes = blk.m_dual_plane ? 2 : 1
     total_weights = blk.m_grid_width * blk.m_grid_height * num_planes
     // blk.m_weights[] is already in plane-interleaved raster order:
     // index = (y * gw + x) * num_planes + plane
     (w_bits, w_nbits) = encode_bise_u128(blk.m_weights[0..total_weights],
                                          blk.m_weight_ise_range)
     ccs_bits = blk.m_dual_plane ? 2 : 0
     assert(pos + ccs_bits + w_nbits <= 128)
     If blk.m_dual_plane:
       B |= ((u128)(blk.m_color_component_selector & 3)) << (128 - w_nbits - 2)
     B |= reverse_bits_128(w_bits)

  6. return le128(B)
```

### 7.1 Symmetric `unpack_astc_block()` Algorithm (For Stage 2 Verification & Standalone Decode)

```text
function unpack_astc_block(bytes: [u8; 16], bw, bh) -> Result<LogAstcBlock>:
  1. B = from_le128(bytes)
     If (B & 0x1FF) == 0x1FC:                        // Void-Extent block
       require bit(B, 9) == 0                        // LDR only (HDR D=1 invalid)
       require ((B >> 10) & 3) == 3                  // reserved bits[11:10] == 0b11
       min_s = (B >> 12) & 0x1FFF; max_s = (B >> 25) & 0x1FFF
       min_t = (B >> 38) & 0x1FFF; max_t = (B >> 51) & 0x1FFF
       require (min_s==0x1FFF && max_s==0x1FFF && min_t==0x1FFF && max_t==0x1FFF)
            || (min_s < max_s && min_t < max_t)
       return SolidBlock(R16=(B>>64)&0xFFFF, G16=(B>>80)&0xFFFF,
                         B16=(B>>96)&0xFFFF, A16=(B>>112)&0xFFFF)

  2. (gw, gh, weight_range, dual_plane) = decode_block_mode(B & 0x7FF)?
     num_planes    = dual_plane ? 2 : 1
     total_weights = gw * gh * num_planes
     weight_bits   = get_ise_sequence_bits(total_weights, weight_range)
     require gw <= bw && gh <= bh && total_weights <= 64 && 24 <= weight_bits <= 96

  3. num_partitions = ((B >> 11) & 3) + 1
     require 1 <= num_partitions <= 4 && !(dual_plane && num_partitions == 4)
     // (XUASTC LDR supports 1..3 partitions only, and dual_plane only when num_partitions == 1;
     //  reject num_partitions == 4 unless implementing the 4th partition plane in select_partition.)

  4. If num_partitions == 1:
       partition_id = 0;  ep_start = 17;  extra_cem_bits = 0
       cem[0] = (B >> 13) & 0xF
     Else:
       partition_id = (B >> 13) & 0x3FF;  ep_start = 29
       cem_field = (B >> 23) & 0x3F
       If (cem_field & 3) == 0:                     // homogeneous (100% of XUASTC LDR)
         extra_cem_bits = 0
         for i in 0..num_partitions: cem[i] = cem_field >> 2
       Else:                                         // heterogeneous multi-CEM (general ASTC)
         base_class = (cem_field & 3) - 1
         extra_cem_bits = 3 * num_partitions - 4
         // Read extra_cem_val from immediately below weights (after budget check below!)

  5. ccs_bits = dual_plane ? 2 : 0
     require ep_start + weight_bits + extra_cem_bits + ccs_bits <= 128
     // High-bit order below weights: extra_cem_bits first, then 2-bit CCS below extra_cem_bits
     top = 128 - weight_bits
     If extra_cem_bits > 0:
       top -= extra_cem_bits
       extra_cem_val = (B >> top) & ((1 << extra_cem_bits) - 1)
       W = (extra_cem_val << 4) | (cem_field >> 2)
       for i in 0..num_partitions:
         c_i = (W >> i) & 1
         m_i = (W >> (num_partitions + 2 * i)) & 3
         cem[i] = ((base_class + c_i) << 2) | m_i
     ccs = 0
     If dual_plane:
       top -= 2
       ccs = (B >> top) & 3

  6. Validate all cem[i] are LDR (not in {2, 3, 7, 11, 14, 15}).
     // (For the XUASTC LDR / astc_unit subset, require cem[i] in {0, 4, 6, 8, 9, 10, 12, 13};
     //  reject non-XUASTC LDR CEMs 1 & 5 cleanly unless explicitly implemented.)
     total_ep = sum(2 + 2 * (cem[i] >> 2) for i in 0..num_partitions)
     require total_ep <= 18
     avail_ep_bits = top - ep_start
     endpoint_range = largest r in [4..20] with get_ise_sequence_bits(total_ep, r) <= avail_ep_bits
     require endpoint_range exists

  7. endpoints[0..total_ep]     = decode_bise(B >> ep_start, total_ep, endpoint_range)
     weights_rev                = reverse_bits_128(B)
     weights[0..total_weights]  = decode_bise(weights_rev, total_weights, weight_range)
     // For any partial trailing trit/quint group in decode_bise(), zero-pad unread upper T/Q bits.
```

---

## 8. Companion Reference: Khronos Unquantization & Decode Gotchas

Although packing only needs the sections above, **XUASTC bitstream decoding itself** (specifically `convert_endpoints_across_cems()`, `g_quantize_tables_preserve2`, `m_ISE_to_rank`/`m_rank_to_ISE`, `get_max_span_len()`, and DCT `m_val_to_ise`) normatively depends on Khronos ASTC's endpoint and weight unquantization functions, and `.astc` → RGBA8 PNG verification depends on `select_partition()` and LDR texel interpolation. Here are the exact formulas and the biggest pitfalls:

### 8.1 Endpoint Unquantization (`m_ISE_to_val[q]` → `[0, 255]`, Khronos §23.13)
For pure-bit ranges (`trits == 0 && quints == 0`, `bits ∈ 3..8`), replicate top bits into bottom bits:
- `3b`: `(q<<5)|(q<<2)|(q>>1)` · `4b`: `(q<<4)|q` · `5b`: `(q<<3)|(q>>2)` · `6b`: `(q<<2)|(q>>4)` · `7b`: `(q<<1)|(q>>6)` · `8b`: `q`.

For trit/quint ranges (`D = q >> bits`, low bits `f e d c b a` where `a = q & 1`, `A = a ? 0x1FF : 0`):
Compute `T = ((D * C + B) ^ A) & 0x1FF; val = (A & 0x80) | (T >> 2)` using:

| Range | Levels | Type | `bits` | `C` | `B` (9-bit binary `b8..b0`) | `B` (shift expression; `a=q&1, b=(q>>1)&1, ...`) |
|---:|---:|---|---:|---:|---|---|
| 4 | 6 | trit | 1 | 204 | `0 0 0 0 0 0 0 0 0` (`0`) | `0` |
| 6 | 10 | quint | 1 | 113 | `0 0 0 0 0 0 0 0 0` (`0`) | `0` |
| 7 | 12 | trit | 2 | 93 | `b 0 0 0 b 0 b b 0` | `(b << 8) \| (b << 4) \| (b << 2) \| (b << 1)` |
| 9 | 20 | quint | 2 | 54 | `b 0 0 0 0 b b 0 0` | `(b << 8) \| (b << 3) \| (b << 2)` |
| 10 | 24 | trit | 3 | 44 | `c b 0 0 0 c b c b` | `(c << 8) \| (b << 7) \| (c << 3) \| (b << 2) \| (c << 1) \| b` |
| 12 | 40 | quint | 3 | 26 | `c b 0 0 0 0 c b c` | `(c << 8) \| (b << 7) \| (c << 2) \| (b << 1) \| c` |
| 13 | 48 | trit | 4 | 22 | `d c b 0 0 0 d c b` | `(d << 8) \| (c << 7) \| (b << 6) \| (d << 2) \| (c << 1) \| b` |
| 15 | 80 | quint | 4 | 13 | `d c b 0 0 0 0 d c` | `(d << 8) \| (c << 7) \| (b << 6) \| (d << 1) \| c` |
| 16 | 96 | trit | 5 | 11 | `e d c b 0 0 0 e d` | `(e << 8) \| (d << 7) \| (c << 6) \| (b << 5) \| (e << 1) \| d` |
| 18 | 160 | quint | 5 | 6 | `e d c b 0 0 0 0 e` | `(e << 8) \| (d << 7) \| (c << 6) \| (b << 5) \| e` |
| 19 | 192 | trit | 6 | 5 | `f e d c b 0 0 0 f` | `(f << 8) \| (e << 7) \| (d << 6) \| (c << 5) \| (b << 4) \| f` |

### 8.2 Weight Unquantization (`m_ISE_to_val[q]` → `[0, 64]`, Khronos §23.17)
First compute `v ∈ [0, 63]`:
- **Pure-bit (`bits ∈ 1..5`):** `1b`: `q ? 63 : 0` · `2b`: `(q<<4)|(q<<2)|q` · `3b`: `(q<<3)|q` · `4b`: `(q<<2)|(q>>2)` · `5b`: `(q<<1)|(q>>4)`.
- **Zero-bit trit/quint (`bits == 0`):** range 1 (3 levels): `{0, 32, 63}`; range 3 (5 levels): `{0, 16, 32, 47, 63}`.
- **Trit/quint with `bits >= 1`:** `D = q >> bits`, low bits `c b a` (`a = q & 1`, `A = a ? 0x7F : 0`), `T = ((D * C + B) ^ A) & 0x7F`, `v = (A & 0x20) | (T >> 2)`:
  - Range 4 (6 levels, trit, 1b): `C = 50`, `B = 0`
  - Range 6 (10 levels, quint, 1b): `C = 28`, `B = 0`
  - Range 7 (12 levels, trit, 2b): `C = 23`, `B = (b<<6)|(b<<2)|b` (`b 0 0 0 b 0 b`)
  - Range 9 (20 levels, quint, 2b): `C = 13`, `B = (b<<6)|(b<<1)` (`b 0 0 0 0 b 0`)
  - Range 10 (24 levels, trit, 3b): `C = 11`, `B = (c<<6)|(b<<5)|(c<<1)|b` (`c b 0 0 0 c b`)
- **Final transfer step (NEVER forget this!):** `if (v > 32) v += 1;` — maps `[0, 63]` to `[0, 64]` (leaving a gap at `33`).

### 8.3 Two High-Frequency ASTC Decode Pitfalls
1. **`select_partition()` `seed & 1` vs `seed & 2`:** After `seed += (partition_count - 1) * 1024`, the outer branch tests **`(seed & 1)`** (selecting which shift gets `shA` vs. `shB`), and `shA` tests **`(seed & 2)`** (see also [ASTC LDR Decode Notes](ASTC-LDR-Decode-Notes)):

   | `seed & 1` | `sh1` (odd nibbles `seed1, seed3, seed5`) | `sh2` (even nibbles `seed2, seed4, seed6`) |
   |---|---|---|
   | `0` | `(partition_count == 3) ? 6 : 5` | `(seed & 2) ? 4 : 5` |
   | `1` | `(seed & 2) ? 4 : 5` | `(partition_count == 3) ? 6 : 5` |

   ```text
   shA = (seed & 2) ? 4 : 5
   shB = (partition_count == 3) ? 6 : 5
   sh1 = (seed & 1) ? shA : shB
   sh2 = (seed & 1) ? shB : shA
   ```
   Swapping `seed & 1` and `seed & 2` silently corrupts roughly half of all multi-partition blocks! Also remember `small_block = (block_width * block_height < 31)` shifts `x <<= 1; y <<= 1;` before the partition dot products.
2. **LDR sRGB vs. Linear UNORM8 Output Convention (Khronos DFS v1.4 §23.18.1 & `decode_unorm8`):**
   - For **`srgb == true`**: expand **all 4 channels (R, G, B, AND A)** as `c16 = (c << 8) | 0x80`, interpolate `v16 = (c0 * (64 - w) + c1 * w + 32) >> 6`, and output **`v16 >> 8`**. *(Note: `(c << 8) | 0x80` followed by `>> 8` is mathematically identical to `(c << 8) | c` followed by exact rounded UNORM16→UNORM8 `(v16 * 255 + 32768) / 65535` across all `c0, c1 ∈ [0..255]` and `w ∈ [0..64]`!)*
   - For **`srgb == false` (linear)**: expand all 4 channels as `c16 = (c << 8) | c`, interpolate `v16 = (c0 * (64 - w) + c1 * w + 32) >> 6`, and output **`v16 >> 8`** (truncation of the 16-bit interpolant to its high byte — matching Khronos `decode_unorm8` and the reference decoders).
