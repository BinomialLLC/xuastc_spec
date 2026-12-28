# XUASTC LDR Decoder State Traces & DCT Intermediates

Machine-readable JSON Lines (`.jsonl`, UTF-8, LF) reference traces generated from the official deterministic scalar C++ XUASTC LDR transcoder (`basisu_transcoder.cpp`, `-ffp-contract=off -DBASISD_SUPPORT_SSE=0`, `basisu_transcoder_init(false)`, verified byte-for-byte identical between GCC and Clang with `0` FMA instructions).

Use these traces to pinpoint the **exact first diverging block, range-coder state, side-stream bit cursor, adaptive quantization step, dequantized coefficient, or IDCT sample** when bringing up or debugging a clean-room XUASTC LDR decoder in any language.

---

## Layout

- [`manifest.json`](manifest.json) — Complete index with source `.ktx2`, `(level, layer, face)`, syntax/profile metadata, counts, and SHA-256 hashes.
- [`verify_traces.py`](verify_traces.py) — Standalone zero-dependency verifier (`python -B corpus/traces/verify_traces.py`). Checks manifest SHA-256s, reconstructs every `.astc` payload from `astc_hex` vs. `corpus/ref/`, checks IEEE-754 `float32` decimal↔hex round-trips, independently verifies adaptive quantization / deadzone dequantization / weight-index rounding in pure Python `float32`, and cross-checks `dct/*_dct.jsonl` `bise_weights` against `state/*.jsonl` `weights`.
- `state/*.jsonl` (**10 files**) — Per-block decoder state traces covering all **6 syntaxes (`s0`–`s5`)**, all **3 profiles** (`full_arith`, `hybrid_zstd`, `full_zstd`), primed & unprimed containers, 1/2/3-stripe layouts, `SOLID`, `RUN`, `RAW`, `REUSE_LEFT`/`UP`/`DIAG`, `cfg_reuse`, `submode_models`, dual-plane, multi-partition, raw & DPCM endpoints, and DCT & DPCM weights.
- `dct/*_dct.jsonl` (**8 files**) — Per-DCT-plane intermediate math traces across all **3 profiles** and all DCT edge cases (`q = 12.5` half-step + DC-only fast path, `q = 45.0` IDCT summation-order / FMA canary, `q = 65/70/80` multi-stripe & dual-plane RGBA, `q = 100.0` max `quant = 1`).

> **Why `s1`/`s2`/`s4`/`s5` start at 72–256 blocks:** The encoder falls back to `full_arith` (`s0`/`s3`) whenever `total_blocks <= 64`, so `s0`/`s3` have 4–12 block bringup traces while `s1`/`s2`/`s4`/`s5` use the smallest existing levels in `corpus/ktx2/`.

---

## Schema 1: State Traces (`state/*.jsonl`)

Each line is one JSON object in strict raster/stripe decode order:

1. **`level_header`** (line 1): `case`, `level`, `layer`, `face`, `syntax` (`0..5`), `profile`, `primed`, `flags`, `stripes`, `bw`, `bh`, `width`, `height`, `blocks_x`, `blocks_y`, `srgb`, `alpha`, `use_dct`, `int_q`, `dct_q`, optional `side_comp_lens[]` & `side_uncomp_lens[]`, and `ref_astc_sha256`.
2. **`stripe_header`** (one per stripe): `stripe`, `first_row`, `num_rows`, `primary_offset`, `primary_len`, `primed`, optional `side_spans` (`[[offset, len], ...]`), and post-header cursor checkpoint (`arith_after_hdr: {len, val, pos}` for `s0/s1/s3/s4`, or `raw_bits_after_hdr` bit offset for `s2/s5`).
3. **`block`** (one per `(bx, by)` in raster order):
   - Mode & coordinates: `stripe`, `bx`, `by`, `mode` (`SOLID` | `RUN_START` | `RUN_CONT` | `RAW` | `REUSE_LEFT` | `REUSE_UP` | `REUSE_DIAG`), `mode_raw` (arith `mode_index` or zstd `mode_byte`), optional `run_len`.
   - Solid blocks: `solid_rgba` (`[r, g, b, a]`).
   - Non-solid/non-run blocks: optional `cfg_reuse` (`-1` none or `0=L, 1=U, 2=LU`), `tm_index`, optional `submode_idx`, optional `cem_base`, `cem`, optional `is_base_ofs`, `num_parts`, optional `part_hash_hit`, `part_id`, `dual_plane`, `ccs`, `ep_ise`, `w_ise`, `gw`, `gh`, `ep_mode` (`RAW` | `DPCM` | `REUSE`), optional `ep_reuse_delta_idx` / `ep_pred_xy` / `ep_use_bc[]`, `endpoints[]`, `w_mode` (`DCT` | `DPCM`), `weights[]` (interleaved across planes).
   - **Post-block stream checkpoints:** `arith_after: {len, val, pos}` (`s0/s1/s3/s4`), `raw_bits_after` (`s2/s5`), and `side_bits_after` (map of non-zero side-stream bit cursors for `s1/s2/s4/s5`).
   - **Emitted physical ASTC block:** `astc_hex` (32 lowercase hex chars = 16-byte ASTC block).
4. **`stripe_end`** (one per stripe): `stripe`, `sync_ok`, final cursor checkpoints.

---

## Schema 2: DCT Intermediates (`dct/*_dct.jsonl`)

1. **`dct_level_header`** (line 1): `case`, `level`, `layer`, `face`, `syntax`, `profile`, `bw`, `bh`, `blocks_x`, `blocks_y`, `int_q`, `dct_q`, `q_clamped`, `jpeg_q_scale` (+ `_hex`), `sx` (+ `_hex`), `sy` (+ `_hex`).
2. **`dct_plane`** (one per DCT-coded `(bx, by, plane)`):
   - Plane & DC state: `stripe`, `bx`, `by`, `plane`, `num_planes`, `gw`, `gh`, `w_ise`, `w_levels`, `dc_levels`, `dc_sym`, `coding_scale`, `mean_weight` (+ `_hex`), `dc_only`.
   - Adaptive quantization: `span_len`, `adaptive_factor`, `weight_quant_factor`, `level_scale` (each with exact IEEE-754 `*_hex`).
   - Sparse AC coefficients (`ac[]`, in exact zigzag decode order): `{zig, x, y, run, mag, sign, coeff, q_base, q_base_hex, quant, dequant, dequant_hex}`.
   - IDCT & reconstruction (row-major `r * gw + c`): `idct_f32[]` (exact `+0.0f` canonicalized scalar outer-product outputs), `idct_hex[]` (exact binary32 hex bits), `weight_idx_0_64[]` (`clamp(int((idct + mean) + 0.5f), 0, 64)`), and `bise_weights[]` (final BISE weight symbols).

> **IEEE-754 float32 convention:** Every `float32` field is published both as a round-trip decimal (`%.9g`) and an exact 8-hex-digit IEEE-754 `uint32` bit pattern (`"0x........"`). Tier 2 (`--strict`) decoders can compare `*_hex` for 0-ULP identity; Tier 1 conformant decoders (e.g. separable IDCT) can compare `idct_f32` within tolerance while checking exact integer equality on `quant`, `dequant_hex`, and `ac[]`.

---

## Included Trace Matrix (All 3 Profiles & All 6 Syntaxes)

| Profile | Syntax | State Trace (`state/*.jsonl`) | DCT Trace (`dct/*_dct.jsonl`) | What It Isolates |
|---|---:|---|---|---|
| **Full Arith** | `s3` | `s3_primed_06_L4.jsonl` (4 blks) | — | **Smallest starter trace** (4 blocks, primed compact `s3`) |
| **Full Arith** | `s0` | `s0_tiny_17_L3.jsonl` (6 blks) | `s0_arith_17_L3_dct.jsonl` (4 planes) | Unprimed `s0`, submode, DP+MP, DCT + DPCM weights |
| **Full Arith** | `s3` | `s3_primed_06_L3.jsonl` (12 blks) | `s3_arith_06_L3_dct.jsonl` (10 planes) | Primed `s3`, `cfg_reuse`, submode, DP+MP, `q=70.0` |
| **Full Arith** | `s0` | `s0_solid_run_29_L0.jsonl` (64 blks) | — | `SOLID` void-extent + `RUN` gamma coding |
| **Full Arith** | `s0` | — | `s0_arith_46_L0_dct.jsonl` (64 planes) | `q=45.0` **IDCT summation-order / FMA canary** |
| **Hybrid Zstd** | `s1` | `s1_hybrid_27_L1.jsonl` (256 blks) | — | Legacy unprimed `s1`, 16 DC-only + 212 AC DCT blocks |
| **Hybrid Zstd** | `s4` | `s4_primed_31_L0.jsonl` (81 blks) | `s4_hybrid_31_L0_dct.jsonl` (100 planes) | Primed compact `s4`, heavy dual-plane + multi-partition (`q=80.0`) |
| **Hybrid Zstd** | `s4` | `s4_stripes_40_L0.jsonl` (100 blks) | `s4_hybrid_40_L0_dct.jsonl` (67 planes) | Unprimed **3-stripe** `s4` with `u32` side-stream offsets (`q=65.0`) |
| **Full Zstd** | `s2` | `s2_zstd_43_L0.jsonl` (72 blks) | `s2_zstd_43_L0_dct.jsonl` (30 planes) | Legacy `s2`, half-step `q=12.5`, DC-only fast path, Zstd XXH64 checksum |
| **Full Zstd** | `s2` | `s2_zstd_42_L0.jsonl` (81 blks) | `s2_zstd_42_L0_dct.jsonl` (31 planes) | Legacy `s2`, `q=100.0` (`quant = 1` max quality), DCT + DPCM |
| **Full Zstd** | `s5` | `s5_stripes_32_L0.jsonl` (100 blks) | `s5_zstd_32_L0_dct.jsonl` (69 planes) | **2-stripe** `s5`, LEB128 varint offsets, RGBA, `SOLID`+`RUN`+`REUSE`, `q=70.0` |

---

## How to Use These Traces to Debug a Decoder

1. **Start with the tiniest trace for the profile you are bringing up:**
   - Full Arith: `state/s3_primed_06_L4.jsonl` (just **4 blocks**!) or `state/s0_tiny_17_L3.jsonl` (**6 blocks**).
   - Hybrid Zstd: `state/s4_primed_31_L0.jsonl` (1 stripe) then `state/s4_stripes_40_L0.jsonl` (3 stripes).
   - Full Zstd: `state/s2_zstd_43_L0.jsonl` (1 stripe) then `state/s5_stripes_32_L0.jsonl` (2 stripes, varint offsets).
2. **Verify `stripe_header` first before debugging block 0:**
   - Check `primary_offset`, `primary_len`, `side_spans` (catches `s4` `u32` vs. `s5` LEB128 varint offset bugs immediately), and `arith_after_hdr` / `raw_bits_after_hdr` (catches System Header `get_bit()` vs. `get_bits(1)` bugs before block 0 even runs!).
3. **Binary-search or log the first diverging `(bx, by)` block:**
   - Print your decoder's decoded fields + post-block cursor (`arith_after: {len, val, pos}` or `raw_bits_after` / `side_bits_after`) + `astc_hex` for each block and diff line-by-line against `state/*.jsonl`.
   - If **`endpoints[]` and `weights[]` match** on block `(bx, by)` but **`astc_hex` differs**, the bug is strictly inside your physical ASTC packer (`pack_astc_block`), not the XUASTC bitstream decoder!
   - If **`arith_after` diverges** on block `(bx, by)` even though the decoded fields match, a probability model update or side-stream bit consumption order diverged on that exact block.
4. **Isolate DCT weight bugs in `dct/*_dct.jsonl` (step-by-step):**
   - **Step A (Level constants):** Compare `q_clamped`, `jpeg_q_scale_hex`, `sx_hex`, `sy_hex` on line 1 (`dct_level_header`).
   - **Step B (Adaptive quant):** On the first diverging `(bx, by, plane)`, compare `dc_sym`, `mean_weight_hex`, `span_len_hex`, `adaptive_factor_hex`, `weight_quant_factor_hex`, and `level_scale_hex`.
   - **Step C (AC decode & dequant):** Compare every entry of `ac[]` (`zig`, `x`, `y`, `run`, `mag`, `sign`, `coeff`, `q_base_hex`, `quant`, `dequant_hex`) — these are exact even for Tier 1 decoders.
   - **Step D (2D IDCT & rounding):** Compare `idct_hex[]` (0-ULP for Tier 2 `--strict`; check `dct/s0_arith_46_L0_dct.jsonl` to catch FMA or wrong summation order), then `weight_idx_0_64[]`, then `bise_weights[]`.
5. **Verify trace integrity at any time:**
   ```bash
   python -B corpus/traces/verify_traces.py
   ```
   This re-checks every SHA-256 in `manifest.json`, reconstructs every `.astc` payload from `astc_hex` against `corpus/ref/`, verifies every `float32` decimal↔hex round-trip and adaptive-quant/dequant formula in pure Python, and cross-checks `dct/*_dct.jsonl` `bise_weights` against `state/*.jsonl` `weights`.
