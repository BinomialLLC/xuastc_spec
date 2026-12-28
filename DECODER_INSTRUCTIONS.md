# Clean-Room XUASTC LDR Decoder Implementation Instructions

This document gives you everything you need to implement an independent, spec-compliant **XUASTC LDR** (4×4 through 12×12) `.ktx2` decoder from scratch, using the normative specifications in [`spec/`](spec/), the conformance test corpus in [`corpus/`](corpus/), and optional machine-checked mathematical proof contracts in [`proofs/`](proofs/README.md) (including [`proofs/portable/`](proofs/portable/README.md)).

---

## 1. Clean-Room Rules & Scope

- **Stay inside this repository.** Use [`spec/`](spec/) as the normative specification, [`corpus/`](corpus/) for test inputs, reference outputs, and debug traces, and [`verify.py`](verify.py) for validation. You may also consult [`proofs/`](proofs/README.md) — including the standalone reusable proof contracts and boundary tests in **[`proofs/portable/`](proofs/portable/README.md)** ([`proofs/portable/AGENTS.md`](proofs/portable/AGENTS.md)) — for optional mathematical guidance, machine-checked properties, and test ideas in any language *(the proof packages never replace the required validation gates)*. Implement the decoder independently; do **not** inspect, copy, or reference external XUASTC / Basis Universal decoder source code.
- **Any implementation language is welcome.** Pick whichever language is easiest and cleanest for you (Rust, C, C++, Go, Zig, Python, TypeScript, Java, C#, etc.).
- **Public external standards boundary:** `spec/` includes **self-contained companion guides and binary layout tables covering 100% of the 2D XUASTC LDR subset** ([`spec/ASTC-Physical-Packing-Guide.md`](spec/ASTC-Physical-Packing-Guide.md), [`spec/ASTC-LDR-Decode-Notes.md`](spec/ASTC-LDR-Decode-Notes.md), and the KTX2 80B Header / 24B Level Index / Seek Table / 44B DFD / KVD tables in [`spec/XUASTC-LDR-Container-and-KTX2.md`](spec/XUASTC-LDR-Container-and-KTX2.md)). We intentionally do **not** duplicate out-of-scope parts of the public Khronos ASTC (3D/HDR), KTX 2.0, or RFC 8878 Zstd specifications — those public standards remain the upstream normative authorities (and Zstd decompression itself should use an off-the-shelf RFC 8878 library). If you hit any deltas or ambiguities, log them in `SPEC_FEEDBACK.md`.
- **External Libraries Barrier — USE A TESTED LIBRARY for Zstandard AND PNG (do NOT hand-roll either!).** We are **not** clean-room specifying Zstandard (RFC 8878) or PNG (RFC 2083). Writing a robust Zstd frame-header parser / custom streaming `realloc` loop **or** a robust PNG encoder from scratch is notoriously tricky in practice (Zstd header flags, dictionary/window limits, multi-MiB buffer-growth offsets, PNG chunk CRC32 ordering `crc32(type || data)`, zlib/Adler-32 framing, filter bytes, and large IDAT splitting are frequent sources of silent corruption and runtime defects — `verify.py` strictly checks every PNG chunk's RFC 2083 CRC32 and Case 52 exercises `> 1 MiB` Zstd side sections).
  - **Zstandard (`syntaxes 1, 2, 4, 5`):** Use a **tested, off-the-shelf RFC 8878 Zstandard library** (`libzstd`, Rust `zstd`/`ruzstd`, C# `ZstdSharp`, Go `klauspost/compress/zstd`, Python 3.14+ stdlib `compression.zstd` or `zstandard`, etc.) via its **standard public API**:
    1. Validate `ExpectedLayout` (`SystemHeader` block size & block counts vs. KTX2 metadata) *before* decompressing any side section.
    2. Query frame 0's declared `Frame_Content_Size` via your Zstd library's public API (e.g., `ZSTD_getFrameContentSize()`), reject unknown/error sizes, and enforce `<= num_blocks * 1024` (Full Zstd `s2`/`s5`) or `<= num_blocks * 576` (Hybrid `s1`/`s4`) and `<= INT32_MAX` per section (plus `max_total <= INT32_MAX` on 32-bit platforms).
    3. Decompress with bounded **one-shot decompression** (e.g., `ZSTD_decompressDCtx()` reusing a single `ZSTD_DCtx` per decoder/thread — faster and avoids hand-rolled streaming `realloc` bugs!) and verify `actual_decompressed_bytes == declared_size`.
    - *(Library checksum caveat: standard one-shot `libzstd` verifies trailing XXH64 checksums automatically; pure-Rust `ruzstd` requires comparing `get_checksum_from_data() == get_calculated_checksum()` explicitly, and streaming readers like Go `klauspost/compress/zstd` must drain each frame through EOF — even when `declared_size == 0` — to trigger checksum verification.)*
  - **PNG (`*_rgba.png`, `*_deblock.png`):** Use a **tested, off-the-shelf PNG encoder library** (`libpng`, `stb_image_write`, `lodepng`, Rust `png`, Go `image/png`, C# `ImageSharp`/`SkiaSharp`, Python `Pillow`, etc. — in Lean 4 / Zig / C / Asm, link `libpng` or `stb_image_write` via FFI rather than writing a custom PNG writer). *(Note: if using `lodepng`, use `LodePNGState` with `state.encoder.auto_convert = 0` so RGB/RGBA outputs stay 8-bit RGB/RGBA instead of silently converting to palette or grayscale.)*
- **Keep your build/output artifacts out of `spec/` and `corpus/`.** Treat the specification kit itself as read-only if building in a separate working directory; if developing inside this repo, put your source code in a new subdirectory (e.g. `src/`) and write decoded outputs to `out/` (which is already listed in `.gitignore`).

### Required Outputs

For any input `.ktx2` file, your decoder should produce, for every image `(level, layer, face)` in the file:

1. **`L<level>_Y<layer>_F<face>.astc`** — Standard 16-byte `.astc` file header (`bytes 0..3`: magic `0x13 0xAB 0xA1 0x5C`; `bytes 4..6`: `u8 block_w`, `u8 block_h`, `u8 1`; `bytes 7..15`: three 24-bit little-endian unsigned integers `width`, `height`, `1`) followed by `blocks_x * blocks_y` physical 128-bit ASTC LDR blocks in row-major order.
2. **`L<level>_Y<layer>_F<face>_rgba.png`** — 8-bit non-interlaced PNG (RGBA or RGB for opaque images) decoded from those ASTC LDR blocks using the level's decode profile (sRGB or linear), with CPU deblocking **OFF**.
3. **`L<level>_Y<layer>_F<face>_deblock.png`** — Required whenever the KTX2 `DeblockFilterID` key resolves to `1`: 8-bit non-interlaced PNG produced by applying the exact 5-tap CPU in-loop deblocking filter (see `spec/Shader-and-In-Loop-Deblocking.md`) to the padded decoded block image before cropping to `(width, height)`.
4. **`SPEC_FEEDBACK.md`** *(Optional)* — If you spot any spec ambiguity, missing table/constant, or friction point while implementing your decoder, you can optionally log it using the template in [Section 7](#7-optional-spec-feedback--pain-points-report-spec_feedbackmd).

When validating against the full conformance corpus, emit outputs into `<out_dir>/<case_id>/` using those exact filenames so [`verify.py`](verify.py) can check every level automatically.

---

## 2. Specification Reading Order

Read the documents in [`spec/`](spec/) in this order (see [`spec/README.md`](spec/README.md) for a full index):

1. [`spec/XUASTC-LDR.md`](spec/XUASTC-LDR.md) — Format overview.
2. [`spec/XUASTC-LDR-Container-and-KTX2.md`](spec/XUASTC-LDR-Container-and-KTX2.md) + [`spec/KTX2-File-Format-Support-Technical-Details.md`](spec/KTX2-File-Format-Support-Technical-Details.md) (§7, DFD, Key/Value Data) — Container parsing.
3. [`spec/XUASTC-LDR-log_astc_block-Structure.md`](spec/XUASTC-LDR-log_astc_block-Structure.md) + [`spec/ASTC-LDR-Decode-Notes.md`](spec/ASTC-LDR-Decode-Notes.md) + [`spec/ASTC-Physical-Packing-Guide.md`](spec/ASTC-Physical-Packing-Guide.md) — Logical ASTC block structure, XUASTC LDR subset boundaries, physical 128-bit packing tables, and Khronos ASTC LDR decode cheat sheet.
4. [`spec/XUASTC-LDR-Range-Coding.md`](spec/XUASTC-LDR-Range-Coding.md) — 32-bit unsigned range coder, binary/multi-symbol models, truncated binary, Gamma contexts.
5. [`spec/XUASTC-LDR-Specification.md`](spec/XUASTC-LDR-Specification.md) — Core bitstream syntax, System Header, Full Zstd profile (syntax 2), block modes, BISE coding, DPCM, and **Appendices 1–3** (partition seeds, configuration table generator, reuse `(dx, dy)` table). *(Reading tip: all normative prose ends before Appendix 1 around line 1450; for Appendices 1–3, load the compact plain-ASCII mirrors in `spec/tables/*.hex.txt` directly rather than reading ~800 lines of inline hex tables into context.)*
6. [`spec/XUASTC-LDR-Arithmetic-Profile.md`](spec/XUASTC-LDR-Arithmetic-Profile.md) — Full Arithmetic (syntax 0) and Hybrid (syntax 1) profiles.
7. [`spec/XUASTC-LDR-Stripes.md`](spec/XUASTC-LDR-Stripes.md) — Striped & primed containers (syntaxes 3, 4, 5), stripe edge/seam rules, Model Priming prior tables, and the FNV-1a priming self-check (`0xAD08C07FA7083F41`).
8. [`spec/XUASTC-LDR-Endpoint-Conversion-for-DPCM-Prediction.md`](spec/XUASTC-LDR-Endpoint-Conversion-for-DPCM-Prediction.md) — Bit-exact integer `convert_endpoints_across_cems()`.
9. [`spec/XUASTC-LDR-Weight-Grid-DCT.md`](spec/XUASTC-LDR-Weight-Grid-DCT.md) — Weight-grid 2D DCT symbol decoding, zigzag order, adaptive quantization, JPEG table sampling, and 2D IDCT.
10. [`spec/Shader-and-In-Loop-Deblocking.md`](spec/Shader-and-In-Loop-Deblocking.md) — `DeblockFilterID` key parsing and exact 5-tap CPU deblocking filter.

---

## 3. Staged Implementation Roadmap

Build and test incrementally! Use `python verify.py out --case <id>` after each stage.

### Stage 1: KTX2 Container, DFD, Seek Table & Key/Value Parsing
- Parse the 80-byte KTX2 header, 24-byte Level Index entries, 44-byte (and legacy/2-sample 60-byte) basic DFD (`colorModel == 169`), Key/Value Data (including `DeblockFilterID`), and 12-byte (or legacy scheme `1` 8-byte) Seek Table entries (`m_slice_byte_offset`, `m_slice_byte_length`, `m_profile`).
- Extract each `(level, layer, face)` bitstream slice and verify its syntax byte (`0..5`).
- **Verify against:** `corpus/manifest.json` metadata on all 64 positive cases (`01`–`64`), including texture arrays (`34`), cubemaps (`35`), legacy scheme `1` (`36`), 60-byte 2-sample DFD (`37`), KVD/`DeblockFilterID` edge cases (`38`), KTX2-vs-stream crop precedence (`39`), and coverage-gap vectors (`44`–`64`, including `> 1 MiB` Zstd side sections, BT.2020 DFD `colorPrimaries = 4`, all stripe counts `1..16` with `R = 4` seams, `RUN > 64`, and DCT AC zero-runs `32..62`). Note: you only need a clean, reliable parser for the **XUASTC LDR KTX2 subset** documented in `spec/XUASTC-LDR-Container-and-KTX2.md` (not a full general KTX 2.0 library).

### Stage 2: Physical ASTC Block Packing + Software ASTC LDR Decoder
- Read [`spec/ASTC-LDR-Decode-Notes.md`](spec/ASTC-LDR-Decode-Notes.md) and [`spec/ASTC-Physical-Packing-Guide.md`](spec/ASTC-Physical-Packing-Guide.md) first so you stay strictly inside the **XUASTC LDR subset** (2D LDR only, 8 LDR CEMs `0, 4, 6, 8, 9, 10, 12, 13`, 1–3 subsets, dual-plane on 1 subset only — no 3D, HDR, CEM 1/5, 4-partition, or dual-plane multi-partition needed!).
- Implement `log_astc_block` → 128-bit physical ASTC block packing and physical `.astc` → RGBA8 software ASTC LDR decoding (Khronos ASTC LDR spec: 11-bit block mode, partition/CEM header, interleaved BISE endpoints & bit-reversed weights, 2-bit dual-plane CCS, LDR void-extent blocks, `hash52` with `bx * by < 31` shift, bilinear weight infill, sRGB vs. linear interpolation).
- **Isolated ASTC unit test (`corpus/astc_unit/`, ZERO XUASTC bitstream needed!):** Decode the 18 tiny standalone physical `.astc` unit vectors in `corpus/astc_unit/` (covering all 14 block sizes, all 87 legal XUASTC `(gw, gh)` grids, all 8 CEMs in sRGB & linear, 1–3 subsets small & large, heterogeneous multi-CEM `extra_cem_bits > 0`, dual-plane CCS `0..3`, void-extent, all 12 weight & 17 endpoint BISE ranges, and odd-dimension crop). Because the 16-byte standalone `.astc` header carries no transfer-function flag, Stage 2 unit filenames encode their transfer function with a normative `_linear.astc` vs. `_srgb.astc` suffix (matching the `srgb` boolean in `corpus/astc_unit/manifest.json`); your Stage 2 driver can either infer sRGB/linear from that filename suffix, accept `--srgb`/`--linear`, or read `corpus/astc_unit/manifest.json`. Write each decoded PNG to `out_unit/<unit_id>_rgba.png` (or `out_unit/<unit_id>/L0_Y0_F0_rgba.png` / `out_unit/<unit_id>/rgba.png`), and validate directly with:
  ```bash
  python verify.py --astc-unit --list
  python verify.py out_unit --astc-unit --strict --summary
  ```
- **Strongly recommended round-trip tip:** While you *can* decode RGBA8 pixels directly from `log_astc_block`, **producing `*_rgba.png` by unpacking and decoding your own emitted physical `.astc` file** (after validating your physical `.astc` decoder with `verify.py --astc-unit`) is strongly recommended: on non-DCT cases `.astc` is checked byte-for-byte by `verify.py`, and on DCT cases (where ±1 weight LSB rounding can make `.astc` bytes differ slightly from reference) round-tripping through your physical `.astc` unpacker proves your packed 128-bit physical ASTC blocks are genuinely valid Khronos ASTC blocks!

### Stage 3: Range Coder, Configuration Tables, Endpoint Conversion & Legacy Non-DCT Decoding
- Implement the 32-bit wrapping unsigned range coder (`arith_dec`, `arith_bit_model`, `arith_data_model`, truncated binary, Gamma contexts) per `spec/XUASTC-LDR-Range-Coding.md`.
- Implement Appendices 1–3 of `spec/XUASTC-LDR-Specification.md` (partition seed tables, `grouped_trial_modes` configuration table generator, reuse XY delta table; verify against their published FNV-1a 64-bit hashes `0x1A87FC05B8555531` + **`0x7919FB5FFFA79271`** 28-entry derived lookup index, `0x8370E037E598AFB0`, `0xAD1C5ED81CE55B1D` — optional plain-ASCII `.hex.txt` mirrors live in `spec/tables/`, convertible via `xxd -r -p` → `.bin` → `xxd -i` and verifiable via `python verify.py --verify-tables`; **tip:** import `spec/tables/appendix1_partition_seed_counts.tsv` directly instead of hand-transcribing all 28 subset counts, as a 1-off typo passes the seed-blob hash while shifting all later offsets).
- Implement the bit-exact integer `convert_endpoints_across_cems()`, `g_quantize_tables_preserve2`, and `g_base_ofs_nudges` per `spec/XUASTC-LDR-Endpoint-Conversion-for-DPCM-Prediction.md` (verify against their 3 published FNV-1a 64-bit hashes `0x3DA7C22028A4A715`, `0x7BF1F7515431988D`, and `0x695EA8D22DB7FC63`).
- **Start bringup on the tiny 64-block synthetic cases (and optional per-block traces) first!**
  - **Debugging shortcut — machine-readable state & DCT traces ([`corpus/traces/README.md`](corpus/traces/README.md)):** Whenever a `.ktx2` level diverges, diff your decoder line-by-line against `corpus/traces/state/*.jsonl` (10 small levels covering all 3 profiles & all 6 syntaxes `s0`–`s5`, starting as tiny as 4 blocks in `s3_primed_06_L4.jsonl` and 6 blocks in `s0_tiny_17_L3.jsonl`, with exact post-block range-coder `{len, val, pos}` / bit-cursor checkpoints and 16-byte `astc_hex`) and `corpus/traces/dct/*_dct.jsonl` (8 DCT intermediate traces covering adaptive quantization, dequantized AC coefficients, IEEE-754 `f32` IDCT outputs, and reconstructed weights across all 3 profiles). See [`corpus/traces/README.md`](corpus/traces/README.md) for the full schema and step-by-step debugging workflow.
  - **`29_synth_4x4_solid_arith_s0_nodct`** (`32x32`, 246 B, `s0`, DCT off): 4 solid-color quadrants — isolates ASTC void-extent (`SOLID`) blocks + minimal range coding (`python verify.py out --case 29`).
  - **`30_synth_4x4_gradient_arith_s0_nodct`** (`32x32`, 962 B, `s0`, DCT off): smooth RGB gradient — isolates simple 1-partition non-DCT endpoints & weights on just 64 blocks (`--case 30`).
- Then verify legacy non-DCT Kodak cases across all 3 profiles:
  - **Syntax 0 (Full Arithmetic, non-DCT):** verify on `01_4x4_arith_s0_nodct` (`python verify.py out --case 01`).
  - **Syntax 1 (Hybrid + Zstd side streams, non-DCT):** verify on `02_4x4_hybrid_s1_nodct` (`--case 02`).
  - **Syntax 2 (Full Zstd, non-DCT):** verify on `03_4x4_zstd_s2_nodct` (`--case 03`), `21_12x12_zstd_s2_nodct_nodeblock` (`--case 21`), and linear RGBA `25_8x8_zstd_s2_rgba_linear` (`--case 25`).
- Because there is NO floating-point DCT in these cases, your `.astc` output MUST be **100% byte-identical** to `corpus/ref/`!

### Stage 4: Stripes, Model Priming & Weight-Grid DCT
- Implement Model Priming (`spec/XUASTC-LDR-Stripes.md`): verify `g_prior_weights[94]` against its standard FNV-1a hash `0x0C1BFD9549D99B63` (optional plain-ASCII mirror in `spec/tables/priming_prior_weights_u16le.hex.txt`), and **run the FNV-1a priming self-check first**: your primed model state hash MUST equal `0xAD08C07FA7083F41` using the **non-standard 19-digit offset basis `1469598103934665603` (`0x14650FB0739D0383`)** (dropped trailing `7`, *not* the standard 20-digit `0xCBF29CE484222325` used by the other 24 hashes!). If this hash matches, every primed model count and cumulative frequency is guaranteed 100% exact!
- Implement striped containers (`syntaxes 3, 4, 5`) with the stripe edge rule and seam rule:
  - Test non-DCT multi-stripe first: `08_6x6_zstd_s5_nodct_stripes` (`s5`, 5 stripes) and `15_8x8_hybrid_s4_nodct_stripes` (`s4`, 3 stripes, primed). Your `.astc` output MUST still be 100% byte-identical!
- Implement Weight-Grid DCT (`spec/XUASTC-LDR-Weight-Grid-DCT.md`: zigzag order, symbol decoding for Zstd/Hybrid/Arith, `compute_level_scale`, `get_max_span_len`, bilinear JPEG quant table sampling, dequantization, and 2D IDCT; verify `g_scale_quant_steps[12]` = `0x90AE677C3E4599FC`, `g_baseline_jpeg_y[8][8]` = `0xAEB6596209AF0419`, and the 649-entry `float32` IDCT basis = `0x9584B56E5C46B7D1`):
  - Bring up DCT on the tiny synthetic cases first: `31_synth_6x6_pattern_hybrid_s4_q80` (`54x54`, 81 blocks, multi-partition + Hybrid `s4` + DCT), `32_synth_8x8_rgba_zstd_s5_q70` (`80x80`, 100 blocks, 2-stripe Zstd `s5` + RGBA + DCT), and `33_synth_12x12_bars_arith_s3_q60_deblock` (`96x96`, 64 blocks, `12x12` Arith `s3` + DCT).
  - Then verify across the remaining Kodak and edge-case tests covering all profiles, block sizes, Q values (`Q = 0.5..100.0`, including odd half-steps), unprimed stripes (`s3` & `s4`), odd dimensions, RGBA, linear, Zstd XXH64 checksums, and full mipmap chains down to `1x1`:
    - `04` (`4x4` `s3` `Q=90` 6 stripes), `05` (`5x4` `s2` `Q=80`), `06` (`5x5` `s4` `Q=70` mips), `07` (`6x5` `s3` `Q=60` linear), `14` (`10x6` `s0` `Q=1` odd), `17` (`8x8` `s2` odd mips + small-mip `s0` fallback), `23` (`4x4` smooth RGBA), `26` (`6x6` `s3` unprimed 5 stripes), `27` (`4x4` `s1` `Q=20` mips), `40` (`6x6` `s4` unprimed multi-stripe), `41` (`Q=0.5`), `42` (`Q=100.0`), and `43` (`Q=12.5` half-step + Zstd `Content_Checksum_Flag=1`).

### Stage 5: In-Loop CPU Deblocking Filter
- Parse `DeblockFilterID` from KTX2 Key/Value Data (`"1"` or `"1\0..."` — i.e., first byte `'1'` at end or followed by NUL → `1`; absent or anything else → `0`).
- Implement the exact 5-tap integer CPU deblocking filter on the **padded whole-block** decoded RGBA8 image (`blocks_x * block_w` by `blocks_y * block_h`), clamping boundary taps to the padded image, and crop to `(width, height)` **after** filtering (see `spec/Shader-and-In-Loop-Deblocking.md`).
- Debug deblocking first on the clean block seams of `32_synth_8x8_rgba_zstd_s5_q70` (RGBA) and `33_synth_12x12_bars_arith_s3_q60_deblock` (`12x12` bars + gradient).
- Note on odd dimensions: cropping **before** deblocking will produce wrong bottom/right edge pixels on odd-dimension cases like `10_6x6_hybrid_s4_q40_odd` (`137x91`), `14_10x6_arith_s0_q1_odd` (`193x127`), and `22_12x12_zstd_s2_q30_deblock_odd` (`197x149`)! Always deblock the padded block-aligned image first, then crop.
- Verify all 64 positive cases (`python verify.py out`), all 40 negative must-reject cases (`python verify.py --invalid --cmd "<decoder_cmd> {input} {out_dir}"`), and the 2,464-file synthetic stress corpus (`python corpus/synthetic_stress/verify_stress.py --cmd "<decoder_cmd> {input} {out_dir}" --summary --strict`) in **both Debug and Release** builds! *(For optional high-volume validation, `corpus/extended_stress/` provides 10,000 sharded synthetic `.ktx2` files via `verify_extended.py`.)*

---

## 4. Conformance Criteria (Two-Tier Goal)

This kit distinguishes two clear tiers:

- **Tier 1 — Conformance (Spec Requirement):** **Bitwise-exact decompression is NOT required** by the XUASTC LDR specification. As documented in `spec/XUASTC-LDR-Weight-Grid-DCT.md` (*Conformance: Accuracy of the DCT Path*), XUASTC LDR — like JPEG — permits any sufficiently accurate 2D IDCT implementation, as long as the quality difference vs. the reference decoder is negligible (roughly on the order of ~0.01–0.1 dB; default `verify.py` mode checks direct PSNR vs. reference, configurable via `--min-psnr`).
- **Tier 2 — Bitwise-Exact Decoding (Explicit Engineering Goal):** Achieving **bitwise-exact decoding (`verify.py --strict`, 0-diff)** **is one of our explicit engineering goals**, even though it is not required by the spec (see [Section 5](#5-engineering-goal-optional-for-conformance-how-to-achieve-bitwise-exact-decompression)).

### What MUST Be Exact
- All container parsing, range coding, model priming, block modes, partition seeds, configuration table decoding, DPCM endpoint conversion (`convert_endpoints_across_cems`), DPCM weight decoding, DCT symbol/zigzag decoding, and `.astc` block packing are purely integer and MUST match the specification bit-for-bit.
- **Every non-DCT `.astc` file** (cases `01`, `02`, `03`, `08`, `15`, `21`, `25`, `29`, `30`, `44`, `45`, `48`, `49`, `52`, `53`, `55`, `57`, `59`, `61`, `63`) MUST match `corpus/ref/` **byte-for-byte**.

### What Is Tolerated on DCT & Decoded RGBA8
- On **DCT-coded levels** (`dct == true`), differences in floating-point IDCT precision, summation order, or FMA contraction can occasionally flip a reconstructed weight by ±1 quantization level when `(mean + idct + 0.5)` falls near an integer boundary. (Case `46_6x6_gap_idct_order_q45_s0` specifically tests Tier 2 `--strict` bit-exactness against FMA contraction and separable IDCT summation order; a conformant separable/FMA decoder still passes default mode on case `46`.)
- A candidate decoder is **CONFORMANT** when:
  - Every `.astc` file has a valid 16-byte header, exact expected byte size (`16 + blocks_x * blocks_y * 16`), valid 128-bit physical ASTC blocks (zero corrupt/error blocks), and **bit-exact equality on all non-weight ASTC fields** (void-extent, block mode, partition ID, CEMs, endpoints, CCS) — enforced automatically by `verify.py` even in non-strict DCT mode.
  - Non-DCT `.astc` outputs are 100% byte-identical, and non-DCT decoded RGBA8 PNGs are pixel-exact (or within ≤ 1 LSB if ASTC decode rounding conventions differ slightly).
  - DCT decoded RGBA8 PNGs (both `_rgba.png` and `_deblock.png`) have only a negligible difference vs. the reference decoder (roughly ~0.01–0.1 dB quality delta) — checked by `verify.py` using a default direct **PSNR(candidate, reference) ≥ 55.0 dB** threshold (configurable via `--min-psnr`) on normal levels, and ≤ 2 LSB max error on tiny mip levels `< 256` pixels such as `1x1`–`8x8`.

### Mandatory Debug + Release Testing Gate
You **MUST** run `verify.py` (`--astc-unit`, the full 64-case positive corpus, and `--invalid`) on **BOTH Debug builds (with checked integer overflow / debug assertions / UBSan+ASan enabled) AND Release builds**.
- **Recommended Fail-Closed Sanitizer & Memory-Safety Commands (by language):**
  - **C / C++:** Build with `-fsanitize=address,undefined -fno-sanitize-recover=all` and run with `ASAN_OPTIONS=detect_leaks=1:abort_on_error=1` and `UBSAN_OPTIONS=halt_on_error=1:print_stacktrace=1` *(default UBSan logs and keeps running with exit `0` unless `-fno-sanitize-recover=all` or `halt_on_error=1` is set! On Windows, prefer MSVC `/fsanitize=address` plus a separate ClangCL UBSan build, as LLVM ClangCL ASan runtimes can fail on some Windows builds)*. Also test a non-ASan build under **Valgrind Memcheck** (`valgrind --leak-check=full --show-leak-kinds=all --errors-for-leak-kinds=all --error-exitcode=1`) to catch uninitialized-value reads and exit-time leaks — prefer static/flat init tables or free any dynamically allocated global tables before returning from `main()` (or via `atexit()` / RAII) so Valgrind reports `0` still-reachable bytes.
  - **Go:** Run `go vet ./...`, `go test -race ./...`, and validate a `-race` binary on `--strict` and `--invalid` (with `--memory-mb 0` on POSIX).
  - **Rust / Zig / C#:** Test Rust Debug (`overflow-checks = true`, plus Miri if any `unsafe` is used), Zig `Debug`/`ReleaseSafe`, and C# Debug with `<CheckForOverflowUnderflow>true</CheckForOverflowUnderflow>`.
- **POSIX `--memory-mb` note for ASan / Go / JVM / .NET:** On Linux/macOS, `verify.py --invalid` defaults to `--memory-mb 256` using `RLIMIT_AS` (virtual address space), which prevents ASan/TSan/MSan shadow mappings (`ReserveShadowMemoryRange failed`) and 64-bit Go/JVM/.NET heap reservations (`failed to reserve page summary memory`) from starting. Pass **`--memory-mb 0`** for those builds (and e.g. `GOMEMLIMIT=256MiB` for Go) while keeping the default `--memory-mb 256` on non-sanitizer native C/C++/Rust Release builds.
- **Why this matters:** Release builds often mask unsigned integer underflows via silent two's-complement wrapping that immediately panic or trigger UB in Debug/sanitizer builds. For example, in ASTC bilinear weight infill (`spec/ASTC-LDR-Decode-Notes.md` §4), writing `w00 = 16 - fs - ft + w11` in unsigned arithmetic underflows whenever `fs + ft > 16` (panicking in Debug mode!), whereas `w00 = 16 + w11 - fs - ft` never underflows because `16 + w11 >= fs + ft` always holds.

### Optional Engineering Hygiene & Extended Verification (Suggestions — Optional 2nd Pass)
The items below are **optional best-practice suggestions** (not conformance requirements). **You may skip the longer runtime checks (input robustness testing, Valgrind, 32-bit cross-builds, and multi-ISA zero-FMA disassembly) on the initial bring-up pass** and instead let the user know at the end of your summary that you can run them in an optional 2nd pass once Gates 1–5 are green:
- **Strict warnings & linters:** C/C++ `-Wall -Wextra -Wdouble-promotion` (MSVC `/W4`); Rust `#![forbid(unsafe_code)]` + `cargo clippy --all-targets`; Go `go vet ./...`; C# `<Nullable>enable</Nullable>`.
- **Input robustness testing (optional 2nd pass):** Exercise the decoder on non-conformant, incomplete, or non-standard inputs under Debug/sanitizers (`ASan+UBSan`, Go `-race`, Zig `ReleaseSafe`, etc.) to catch unexpected panics, divide-by-zero, slice OOB, or hangs.
- **32-bit portability check (optional 2nd pass, where supported):** Validate a 32-bit target (`-m32`, MSVC x86, `GOARCH=386`, Zig `-Dtarget=x86-linux-gnu`, or `wasm32`) on `--strict` and `--invalid` to catch `size_t`/`usize`/`int` overflow on KTX2 offsets and `16 + bx*by*16`.
- **Stateless / thread-safe design & 1-second self-test:** Keep per-decode state off mutable globals (only read-only init-once tables) so multi-threaded/batch decoding is race-free, and run all 25 FNV-1a self-check hashes in a fast `--selftest` / unit test.

#### Recommended Language-Specific Implementation Notes (Empirical — Discovered During Testing)
These are **recommendations** to implementers based on concrete pitfalls we discovered while testing independent clean-room decoders across languages and compilers (not extra conformance requirements or extra test chores):

| Language | Recommended Implementation Notes |
|---|---|
| **C / C++** | Use `sqrtf`/`floorf`/`fabsf` (unqualified `sqrt`/`floor` on `float` promotes to `double` on Linux GCC); pass `-ffp-contract=off` (+ `-mno-fma` on GCC x86/x64 `-march=native`, and `-msse2 -mfpmath=sse` on 32-bit x86 `-m32`) & put `#pragma` guards *before* `#include`s; short-circuit `arith_dec` on sticky `error` (`inv_19`); free init-once heap tables or use static/BSS storage for clean Valgrind; guard `w * h * 4` on standalone `.astc`. |
| **Rust** | Prefer `zstd`/`zstd_safe` (`get_frame_content_size` + reused `DCtx::decompress`, auto-verifies XXH64); if using pure-Rust `ruzstd`, explicitly compare `get_checksum_from_data() == get_calculated_checksum()` (`inv_02`); write `w00 = 16 + w11 - fs - ft` and use `.wrapping_*()` in `hash52`/FNV-1a/`ArithDec`; cap single Zstd sections at `256 MiB - 1` on 32-bit with `try_reserve()`. |
| **C# / .NET** | Use `>>>` / `uint` casts for logical right-shifts; explicitly narrow `float` intermediates on legacy Mono x86 (`conv.r4`) and avoid Unity Burst `FloatMode.Fast` / `FusedMultiplyAdd`; prefer `ZstdSharp` one-shot `Decompressor.GetDecompressedSize()` + `Unwrap()` (if using streaming `DecompressionStream`, drain to EOF for XXH64 checks); pass `--memory-mb 0` on POSIX `--invalid`. |
| **Go** | Wrap *every* `a * b` inside `a*b + c` with `float32(a * b)` (including deadzone dequant `float32(quant) * 0.5`, not only IDCT) to prevent `GOAMD64=v3`/`arm64` FMA; use `klauspost/compress/zstd`'s public `Header.Decode()` + bounded `DecodeAll` (with `WithDecoderMaxWindow(128<<20)`; if using a streaming `Decoder`, drain to `io.EOF` even when `declared_size == 0` for XXH64 checks); pass `--memory-mb 0` + `GOMEMLIMIT=256MiB` on POSIX `--invalid`. |
| **Zig** | Left-associative `comptime_int + u32 + u64` evaluates `(comptime_int + u32)` in **`u32`** (panicking in `ReleaseSafe` / wrapping in `ReleaseFast` on huge lengths like `header_size + arith_len + sum`) — cast `@as(u64, header_size) + ...` first; use `+%`/`-%`/`*%` for `hash52`/FNV-1a/DPCM; avoid `@mulAdd`; call `ZSTD_getFrameContentSize()` + reused `ZSTD_decompressDCtx()` rather than hand-parsing Zstd headers. |
| **x86-64 Asm** | Maintain `rsp % 16 == 0` before *every* `call` (even internal leaf helpers) and restore identical callee-saved regs (`rbx`/`rbp`/`r12`–`r15`) on all error exits; guard every `div`/`idiv` against `0` (`#DE`); emit strict scalar SSE2 `mulss`/`addss` (0 FMA, 0 x87) + `cvtss2sd` → `cos()` → `cvtsd2ss` for IDCT basis. |
| **Lean 4** | Use strict `Float32` (never `Float`, which is binary64) + `Float32.ofBits` + **package-level** `moreLeancArgs = ["-ffp-contract=off"]` in `lakefile.toml` (setting it only on `[[lean_exe]]` misses `[[lean_lib]]` objects like `Dct.c`, and `leanc` ignores shell `CFLAGS`; verify 0 FMA in a separate disassembly check with `-march=x86-64-v3`, not by leaving `-mfma` in release builds); bind tested **`libzstd`** and **`libpng` / `stb_image_write`** (prefer keeping allocating, mutating, or file-writing C FFI bindings in `IO` and returning newly allocated `ByteArray`s from C rather than mutating borrowed `@& ByteArray` buffers behind pure `opaque` declarations); prefer guarded `ByteArray.get` over `ByteArray.data.getD` in byte-reading loops (`ByteArray.data` copies into a boxed `Array UInt8` in $O(N)$ per access); pass `exact := false` to `ByteArray.copySlice` inside loops (default `exact := true` causes $O(N^2)$ realloc+`memcpy` on 4K images); use unboxed `ByteArray` (not boxed `Array UInt8`) for pixel buffers; parenthesize mixed bitwise (`<<<`/`>>>`/`&&&`/<code>&#124;&#124;&#124;</code>) and arithmetic expressions; guard `a >= b` before saturating `Nat` subtraction; pass `--memory-mb 0` on POSIX `--invalid` for `libleanshared.so`; and consult [`proofs/portable/`](proofs/portable/README.md) (`XuastcLaws`) + run `#print axioms` on any proof theorems (rejecting `sorryAx`/`Lean.ofReduceBool`/`Lean.trustCompiler`). |
| **Python** | Built-in `float` is IEEE-754 binary64 (`float64`) — use `numpy.float32` (or `struct` f32 rounding) with the scalar outer-product loop in §5 item 3; avoid BLAS-backed `@`/`np.matmul`/`np.dot` anywhere (not only in DCT, or set `OPENBLAS_NUM_THREADS=1`, as BLAS thread pools can stall under `verify.py --invalid`'s 256 MiB memory cap); for Zstd use Python 3.14+ stdlib `compression.zstd` (`get_frame_info()` + `ZstdDecompressor.decompress(data, max_length=declared + 1)` with `eof` and `unused_data` checks) or `zstandard` (`get_frame_parameters()` + `decompress()`); use `Pillow` for PNG. |

### Input Validation & Conformance Checklist
Your decoder must reject invalid, incomplete, or non-conformant inputs cleanly (returning a graceful error with a non-zero exit code — never panicking, crashing, asserting, hanging, or OOMing):
- **KTX2 container limits & overflow-safe 64-bit bounds:** Enforce `file_len <= UINT32_MAX`, `1 <= pixelWidth, pixelHeight <= 16384`, `1 <= levelCount <= min(16, floor(log2(max(pixelWidth, pixelHeight))) + 1)` (prevents `>> 32` shift bugs), `layerCount <= 65535`, `<= 4,096` KVD entries, and `total_blocks <= 2^24` (`DEFAULT_MAX_BLOCKS = 16,777,216`, also on raw standalone level streams). Validate every section offset/length in overflow-safe 64-bit arithmetic (`ofs <= file_len && len <= file_len - ofs`, without truncating `u64` to 32-bit `usize`) **before** indexing any bytes — in particular, check `sgdByteOffset + sgdByteLength <= file_len` *before* inspecting `sgdPadding` bytes `[meta_end .. expected_sgd_offset)`, and reject any seek-table entry with `m_slice_byte_length == 0` or `(uint64_t)m_slice_byte_offset + (uint64_t)m_slice_byte_length > levels[level_index].byteLength`.
- **`ExpectedLayout`-before-Zstd & deferred output allocations:** Parse the image's `SystemHeader` (and stripe headers) and cross-check `(block_width, block_height)` and `(num_blocks_x, num_blocks_y)` against the KTX2 DFD and level dimensions *before* allocating or decompressing any Zstd side section or block/pixel buffer. Defer allocating decoded block and RGBA8 output buffers until *after* headers and Zstd budgets pass, and use overflow-safe 64-bit math for byte-to-bit length checks (`(u64)len * 8`, `16 + (u64)bx * (u64)by * 16`) so 32-bit targets cannot overflow `usize`.
- **Zstd public-API budget & XXH64 checksum enforcement:** Use your off-the-shelf Zstd library's standard public API (`ZSTD_getFrameContentSize()` + one-shot `ZSTD_decompressDCtx()` / `ZSTD_decompress()`): require a known `Frame_Content_Size` on frame 0 (reject unknown-FCS frames), enforce `<= num_blocks * 1024` bytes for Full Zstd (`s2`/`s5`) and `<= num_blocks * 576` bytes for Hybrid (`s1`/`s4`) (per section and total across sections), `<= INT32_MAX` per section (plus `sign_bits <= INT32_MAX` on striped `s4, s5` and recommended on legacy `s1, s2`), plus 32-bit platform caps (`max_total <= INT32_MAX`, and recommended `<= 256 MiB - 1` per-section Zstd output as in Rust/C#), and verify `actual_decompressed_bytes == declared_size`. Ensure your Zstd library rejects frames requiring an external dictionary and verifies any trailing XXH64 content checksum (`ruzstd` requires an explicit `get_checksum_from_data() == get_calculated_checksum()` check, and streaming readers such as Go `klauspost/compress/zstd` must drain each frame through EOF).
- **Additional container & table hygiene:** Check input file size (`<= UINT32_MAX`) before reading the whole file into memory; track KVD duplicate keys with zero-copy borrowed slices (never cloning arbitrarily large keys into owned allocations); store BISE `levels` (`2..256`) in `u16`/`usize` (never `u8`, where `256` truncates to `0`); and run the priming self-check (`0xAD08C07FA7083F41`) automatically once per process (fail-closed) before decoding the first primed level.
- **KTX2 cropping precedence:** When block counts `(num_blocks_x, num_blocks_y)` match but a stream's `SystemHeader` pixel dimensions differ from the KTX2 level dimensions `max(1, pixelWidth >> p)` × `max(1, pixelHeight >> p)`, use the **KTX2 level dimensions** for final RGBA8 cropping and `.astc` file header dimensions (while deblocking always operates on the padded whole-block grid first).
- **Striped & bitstream integrity:** Validate striped container headers (`magic == 0x54`, `flags` bits 1–7 clear on syntaxes `3`–`4` — syntax `5` has a 3-byte header with NO `flags` byte — canonical LEB128 varints, exact sum of stripe/side lengths, `sum(num_block_rows) == blocks_y`, seam rule, and identical System Headers across all stripes). Reject truncated arithmetic streams (`< 5` bytes), out-of-range symbols/CEMs/block sizes, invalid reuse coordinates (including across stripe boundaries), and missing/mismatched end-of-level sync markers.
- **Divide-by-zero & zero-divisor safety on non-conformant or incomplete inputs:** Never divide or take modulo by an unvalidated or unrenormalized denominator:
  1. **Range coder (`arith_dec`):** If `get_bits(n)` latches `error = true` on `v >= 2^n` and returns before `renorm()`, `length` stays `< ARITH_MIN_LEN`. Every range-coder method (`get_bits`, `get_bit`, `decode_bit`, `decode_sym`, `renorm`) **MUST** short-circuit immediately when `error` is set (and guard `length < (1u << n)` / `length == 0` / `scale == 0`) — otherwise the next `get_bits(16)` shifts `length >>= 16` to `0` and crashes with integer divide-by-zero (`SIGFPE` / `0xC0000094`) or infinite-loops in `renorm()`. Also reject `decode_truncated_binary(n)` with `n < 2`.
  2. **Block/grid dimensions:** Validate `(bw, bh)` is one of the 14 legal ASTC block sizes (`bw, bh >= 4`) before computing `(w + bw - 1) / bw`, ASTC infill `ds = (1024 + (bw >> 1)) / (bw - 1)` (`bw == 1` divides by zero!), or stripe seam `4 / gcd(bh, 4)`. Validate `grid_w, grid_h >= 2` and `num_blocks_x >= 1` before `% grid_w`, `/ grid_w`, or `1.0f / N`.
  3. **DPCM modulo (`% num_levels`):** Store BISE `levels` (`2..256`) in `u16`/`uint32`/`usize` (never `u8`, where `256` wraps to `0` → `% 0` `SIGFPE`!) and validate `ise_range` before table lookup.
  4. **DCT scaling:** Validate `dct_q_field in 1..=200` (clamp `q` to `[1.0f, 100.0f]` before `5000.0f / q`) and enforce `max(span_len, 14.0f)` before `64.0f / span`.
- **Automated negative suite:** Validate all 40 non-conformant `.ktx2` files in `corpus/invalid/` (plus automatic positive control checks) with `python verify.py --invalid --cmd "<decoder_cmd> {input} {out_dir}"` (both Debug and Release builds must return a clean non-zero application error with zero panics, crashes, or timeouts).

### Master Rejection-Rule Index (Mapped to `corpus/invalid/`)

| Rule # | Category | Normative Requirement (MUST Reject on Violation) | Covered By |
|---:|---|---|---|
| **R-01** | KTX2 bounds | `file_size <= UINT32_MAX`; all section ranges (`dfd`, `kvd`, `sgd`, `sgdPadding`, `levels[]`) checked in 64-bit arithmetic before reading | `inv_01` |
| **R-02** | KTX2 padding | Zero-filled `sgdPadding` (`0..7` bytes) and `kvd` `valuePadding` (`0..3` bytes) | `inv_10`, `inv_34` |
| **R-03** | KTX2 limits & DFD | `1 <= pixelWidth, pixelHeight <= 16384`; `1 <= levelCount <= min(16, max_mips)`; `layerCount <= 65535`; square cubemaps (`faceCount == 6`); `<= 4096` KVD entries; no duplicate KVD keys; DFD byte `+12` `colorModel == 169`, byte `+14` `transferFunction ∈ {1, 2}` (accepting any byte `+13` `colorPrimaries`), and legal 2D ASTC block size | `inv_04`, `inv_05`, `inv_12`, `inv_20`, `inv_33`, `inv_35`, `inv_36`, `inv_37` |
| **R-04** | KTX2 seek table | `m_slice_byte_length > 0` and `(u64)m_slice_byte_offset + m_slice_byte_length <= levels[p].byteLength` | `inv_07` |
| **R-05** | `ExpectedLayout` | Stream `SystemHeader` `(block_width, block_height)` and `(num_blocks_x, num_blocks_y)` must match KTX2 DFD/level before Zstd decompression or allocation | `inv_03` |
| **R-06** | Zstd framing | Standard Zstd frame with declared `Frame_Content_Size`, no external dictionary, and `actual == declared` (via your Zstd library's standard public API) | `inv_09`, `inv_18`, `inv_32` |
| **R-07** | Zstd checksum | Trailing 4-byte XXH64 content checksum verified whenever `Content_Checksum_Flag == 1` | `inv_02` |
| **R-08** | Zstd budget | Each section `<= INT32_MAX` and sum `<= num_blocks * (1024 or 576)` bytes (plus 32-bit caps) checked before allocation | `inv_03`, `inv_11`, `inv_31` |
| **R-09** | Striped headers | Magic `0x54`, flags bits 1–7 clear (`s3`/`s4`), canonical LEB128 varints `<= UINT32_MAX` (`s5`), valid side offsets (`s4`), exact section sums, seam rule, identical stripe `SystemHeader`s | `inv_06`, `inv_08`, `inv_17`, `inv_38`, `inv_39`, `inv_40` |
| **R-10** | Exact consumption | Every `s4`/`s5` stripe must consume its exact side-stream sub-span (no over-read, no unread trailing bytes) and `s5` `raw_bits` | `inv_14` |
| **R-11** | Block commands & DCT | `RUN` never crosses block rows or starts at `(0, first_row)`; `REUSE` / DPCM predictor must be in-bounds (`idx < 32`, in-stripe) and not `SOLID` (`tm_index >= 0`); TM/partition hash hits must be populated; DCT `q ∈ [1, 200]`, `run ∈ 0..total-1-pos` or `64` (`zig < total`); final `0xAF` sync marker must match | `inv_13`, `inv_15`, `inv_16`, `inv_21`–`inv_30` |
| **R-12** | Range coder | `ArithDec::get_bits(n)` must reject `v >= 2^n` (or enforce caller upper bounds on every field) without leaving `length` unrenormalized and dividing by zero on subsequent calls; `decode_gamma` `k > 16` invalid | `inv_19` |

---

## 5. Engineering Goal (Optional for Conformance): How to Achieve Bitwise-Exact Decompression

While bitwise exactness is **not** required by the XUASTC LDR specification for conformance, **achieving bitwise-exact decoding (`verify.py --strict`, 64/64 positive cases, 0 diffs) is one of our explicit engineering goals**. Aim for `--strict` where practical, and report any missing spec detail that prevented bit-exact matching in `SPEC_FEEDBACK.md` (even if default conformance mode already passes).

To match the reference C++, Rust, and C# decoders **100% bit-for-bit across OSes, ISAs, compilers, and `libm` implementations**, we **recommend** the following empirical compiler/toolchain settings and implementation choices (discovered during cross-compiler and cross-ISA testing):

1. **Disable floating-point contraction (FMA), keep default round-to-nearest-even (`FE_TONEAREST`), use strict IEEE-754 binary32 (`float` / `f32`), and use explicit `float` math functions (`sqrtf`, never unqualified `sqrt`/`floor`/`round`/`fabs` on `float`):**
   - C/C++ Clang/GCC: `-ffp-contract=off` (and avoid `-ffast-math`; on GCC x86/x64 with `-march=native`, also pass `-mno-fma`; on 32-bit x86 `-m32`, pass `-msse2 -mfpmath=sse` to avoid 80-bit x87 excess precision; on Intel `icx` pass `-fp-model=precise -ffp-contract=off`; on VS `ClangCL` pass `/clang:-ffp-contract=off`)
   - MSVC: `/fp:precise` (and `#pragma fp_contract(off)` if needed)
   - **Recommended C/C++ in-file FP-contraction pragmas** (place at the top of your DCT `.c`/`.cpp` file *before* `#include`s to avoid GCC `_FORTIFY_SOURCE` option mismatches; complements — does not replace — CLI `-ffp-contract=off`, since Clang ignores the pragma when `-ffp-contract=fast` is passed explicitly):
     ```c
     #if defined(__FAST_MATH__) || defined(_M_FP_FAST) || (defined(__FINITE_MATH_ONLY__) && (__FINITE_MATH_ONLY__ != 0))
     #  error "Fast-math breaks XUASTC DCT bit-exactness; disable -ffast-math / -ffinite-math-only / /fp:fast"
     #endif
     #if defined(__clang__)
     #  pragma clang fp contract(off)
     #elif defined(_MSC_VER)
     #  pragma fp_contract(off)
     #elif defined(__GNUC__)
     #  pragma GCC optimize("fp-contract=off")
     #elif defined(__STDC_VERSION__)
     #  pragma STDC FP_CONTRACT OFF
     #endif
     ```
   - Lean 4: set **package-level** `moreLeancArgs = ["-ffp-contract=off"]` in `lakefile.toml` (not only on `[[lean_exe]]`, which skips `[[lean_lib]]` modules, and not just shell `CFLAGS`, which `leanc` ignores); verify 0 FMA in a separate disassembly check with `-march=x86-64-v3` (without leaving `-mfma` in portable release builds)
   - Rust: standard `f32` arithmetic (Rust does not emit FMA unless `.mul_add()` is called)
   - Go: wrap products in `float32(a * b)` to suppress implicit FMA on amd64/arm64; C#/Unity: CoreCLR/Mono do not contract, whereas Unity IL2CPP Clang and Burst `FloatMode.Fast` can
   - Runtimes with wider intermediates (e.g. x87 or legacy JITs): narrow intermediate products/sums to IEEE-754 `f32`.
2. **Precompute the 2D IDCT basis constants `C_N[k][x]` in `f32` (narrowing `double` transcendentals to `float` for 0-ULP cross-`libm` parity):**
   - Follow *The Reference Transcoder's IDCT* in [`spec/XUASTC-LDR-Weight-Grid-DCT.md`](spec/XUASTC-LDR-Weight-Grid-DCT.md#the-reference-transcoders-idct):
     - `pi_f = 3.14159274f` (`pi` rounded to IEEE-754 `f32`)
     - `alpha(0) = sqrtf(1.0f / N)`, `alpha(k > 0) = sqrtf(2.0f * (1.0f / N))`
     - `angle = (pi_f * (float)((2 * x + 1) * k)) / (2.0f * (float)N)`
     - `C_N[k][x] = 0.0f` when `(2 * x + 1) * k` is an odd multiple of `N`, else `alpha(k) * (float)cos((double)angle)` (narrowing `double` `cos` to `float` provides a 29-bit rounding margin so `glibc`, `UCRT`, `libSystem`, `musl`, and `Bionic` agree to 0 ULP).
     - **Self-checks:** Hashing `g_scale_quant_steps[12]` (`48` bytes LE `f32`), `g_baseline_jpeg_y[8][8]` (`64` bytes row-major `u8`), and all `649` little-endian `f32` IDCT basis constants (`N = 2..=12`, `k = 0..=N-1`, `x = 0..=N-1`, `2,596` bytes) with standard 64-bit FNV-1a (`0xCBF29CE484222325` / `0x100000001B3`) MUST equal **`0x90AE677C3E4599FC`**, **`0xAEB6596209AF0419`**, and **`0x9584B56E5C46B7D1`**, respectively.
3. **Use the exact sparse outer-product IDCT summation order:**
   - Iterate nonzero coefficients `(u, v, val)` in decode/zigzag order, compute `s = C_gh[u][r] * val`, accumulate `out[r][c] = 0.0f + (s * C_gw[v][c])` for the first coefficient and `out[r][c] += s * C_gw[v][c]` thereafter, then compute `clamp((int)((mean + out[r][c]) + 0.5f), 0, 64)`.
4. **Match exact integer ASTC LDR texel decode & CPU deblocking:**
   - Implement exact Khronos ASTC LDR integer weight infill (`(p00*w00 + p01*w01 + p10*w10 + p11*w11 + 8) >> 4`) and exact LDR endpoint interpolation (`((c0 * (64 - w) + c1 * w + 32) >> 6) >> 8`): linear mode uses Khronos **`decode_unorm8`** (all 4 channels `(c << 8) | c`, high-byte `>> 8`); sRGB mode uses **Khronos DFS v1.4 §23.18.1** (*Weight Application*: all 4 channels including alpha `(c << 8) | 0x80`, high-byte `>> 8`; see [`spec/ASTC-LDR-Decode-Notes.md`](spec/ASTC-LDR-Decode-Notes.md#5-ldr-color-endpoint-modes-8-cems--interpolation)). Validate your physical `.astc` decoder directly on all 18 vectors in `corpus/astc_unit/` with `python verify.py out_unit --astc-unit --strict --summary`.
   - Implement the exact integer 5-tap deblocking formulas from `spec/Shader-and-In-Loop-Deblocking.md` (`(sum + 3) / 6` on corners, `(sum + 1) / 3` on horizontal/vertical edges).
5. **Recommended Disassembly Check — Verify Zero Leaked FMA Instructions (Any Language):**
   - Even when source code looks clean, compilers and AOT toolchains can silently contract `a * b + c` into hardware FMA — e.g. GCC `-march=native` without `-mno-fma`, ClangCL without `/clang:-ffp-contract=off`, an unguarded `a*b + c` in Go (`GOAMD64=v3`/`arm64`), or Unity IL2CPP Clang / Burst `FloatMode.Fast`.
   - **General 3-step procedure (applicable to any compiled, AOT, or JIT language):**
     1. **Target an FMA-capable ISA:** Build (or run under the JIT) in Release mode targeting a CPU with hardware FMA (x86-64 AVX2+FMA3 / `haswell` / `x86-64-v3`, ARM64/AArch64, RISC-V, or PowerPC64) with your language's no-FMA settings active.
     2. **Disassemble only your own DCT/IDCT code — and verify the dump is non-empty:** Scope output to your DCT/IDCT object file, package, or methods (never scan the whole linked binary, which pulls in `libzstd`, `libm`, libc, or runtime startup code). **Sanity-check first that your scoped dump is non-empty and actually shows your DCT float instructions** (`mulss`/`vmulss`/`fmul`/`fmuls`) — if a small DCT helper was inlined away, piping 0 lines to `grep` produces a silent false pass (add a temporary `#[inline(never)]` / `__attribute__((noinline))` / `[MethodImpl(MethodImplOptions.NoInlining)]` or inspect the caller).
     3. **Assert 0 FMA mnemonics** across the disassembled DCT/IDCT functions (on 32-bit x86, also confirm scalar SSE2 `mulss`/`addss` is emitted rather than legacy 80-bit x87 `fmul`/`fadd`/`fld`):
        - **x86-64 (FMA3/FMA4):** `vfmadd*`, `vfmsub*`, `vfnmadd*`, `vfnmsub*`, `vfmaddsub*`, `vfmsubadd*`
        - **ARM64 / RISC-V / PowerPC64:** `fmadd*`, `fmsub*`, `fnmadd*`, `fnmsub*`, `fmla`/`vfmla`, `fmls`/`vfmls`, RVV `vfmadd.*`/`vfmacc.*`/`vfmsac.*`, PowerPC VSX/VMX `xsmadd*`/`xsmsub*`/`xvmadd*`/`xvmsub*`/`vmaddfp`/`vnmsubfp` *(note: ARM64 `fmaxs`/`fmins` are min/max, **not** FMA)*
        - **WebAssembly / JS / Python:** Standard WASM (`f32.mul` + `f32.add`), JS `Math.fround`, and scalar `numpy.float32` elementwise ops (note: Python's built-in `float` is `float64`, so use `numpy.float32` or `struct` for `float32` rounding) have no implicit FMA — avoid WASM relaxed-SIMD `f32x4.relaxed_madd`, BLAS-backed `np.matmul`/`@`/`np.dot` (use the sparse scalar outer-product loop in item 3 above), explicit `fma()`/`mul_add()`, and native extensions built with `-ffast-math`.
   - **Concrete examples (verify the scoped dump is non-empty first, then confirm each FMA `grep`/`findstr` returns 0 matches):**
     - **C / C++ / Zig / Swift / NativeAOT (`objdump` or `llvm-objdump`):**
       ```bash
       # Compile your DCT/IDCT TU for an FMA-capable ISA with your no-FMA flags
       # (e.g. Clang: -O2 -march=haswell -ffp-contract=off; GCC: -O2 -march=haswell -mno-fma -ffp-contract=off)
       objdump -d dct.o | grep -iE '\b(v?fn?(madd|msub|maddsub|msubadd)[0-9]*(ss|sd|ps|pd)|v?fn?(madd|msub)[sd]?|v?fml[as]|vfn?m(acc|sac)|x[sv]n?(madd|msub)[am][sd]p|vn?(madd|msub)fp)\b'
       ```
       *(Windows MSVC: `dumpbin /DISASM dct.obj | findstr /I /R "\<vfmadd \<vfnmadd \<vfmsub \<vfnmsub \<fmadd \<fmsub \<fnmadd \<fnmsub \<fmla \<fmls"` — should print nothing.)*
     - **Go (`go tool objdump`, including cross-compiled `arm64`):**
       ```bash
       # Use '^main\.' for package main, '^<your_module>/' for subpackages, or '^<your_pkg>\.' for a single-segment package
       GOAMD64=v3 go build -o /tmp/dec_v3 .
       go tool objdump -s '^main\.|^<your_module>/' /tmp/dec_v3 | grep -iE '\b(v?fn?(madd|msub|maddsub|msubadd)[0-9]*(ss|sd|ps|pd)|v?fn?(madd|msub)[sd]?|v?fml[as]|vfn?m(acc|sac)|x[sv]n?(madd|msub)[am][sd]p|vn?(madd|msub)fp)\b'
       GOARCH=arm64 go build -o /tmp/dec_arm64 .
       go tool objdump -s '^main\.|^<your_module>/' /tmp/dec_arm64 | grep -iE '\b(v?fn?(madd|msub|maddsub|msubadd)[0-9]*(ss|sd|ps|pd)|v?fn?(madd|msub)[sd]?|v?fml[as]|vfn?m(acc|sac)|x[sv]n?(madd|msub)[am][sd]p|vn?(madd|msub)fp)\b'
       ```
     - **Rust (`llvm-objdump` / `objdump`):**
       ```bash
       # x86-64: target-cpu=haswell (on ARM64, use target-cpu=native); mark DCT helper #[inline(never)] if inlined
       RUSTFLAGS="-C target-cpu=haswell" cargo build --release
       llvm-objdump -d --demangle target/release/<binary> | awk '/^[0-9a-f]+ <.*<dct_fn_name>.*>:/,/^$/' | grep -iE '\b(v?fn?(madd|msub|maddsub|msubadd)[0-9]*(ss|sd|ps|pd)|v?fn?(madd|msub)[sd]?|v?fml[as]|vfn?m(acc|sac)|x[sv]n?(madd|msub)[am][sd]p|vn?(madd|msub)fp)\b'
       ```
     - **Managed / JIT runtimes (C# .NET, Java/Kotlin JVM):**
       - **.NET / CoreCLR / NativeAOT:** RyuJIT does not contract standard `float` `a * b + c` (never call `MathF.FusedMultiplyAdd` / `Fma.*`). On .NET 7+, you can still verify emitted assembly in Release mode with `DOTNET_JitDisasm="*Dct*"` (or `*Idct*`), and inspect NativeAOT / Unity IL2CPP / Burst outputs with `objdump`/`dumpbin`.
       - **JVM (HotSpot):** Per JLS §15.4 / JEP 306, HotSpot does not contract standard `a * b + c` into FMA (never call `Math.fma` or Vector API `fma`); you can still inspect JITted DCT methods with `-XX:+UnlockDiagnosticVMOptions -XX:+PrintAssembly` (with `hsdis`).

---

## 6. Running `verify.py`

`verify.py` uses **Python 3 standard library only** (zero `pip install` needed):

```bash
# Verify all 5 spec/tables/*.hex.txt + .tsv files against the Markdown specs (FNV-1a + invariants)
python verify.py --verify-tables

# Stage 2 standalone physical .astc -> _rgba.png unit tests (18 vectors)
python verify.py --astc-unit --list
python verify.py out_unit --astc-unit --strict --summary

# List all 64 positive conformance test cases and their parameters
python verify.py --list

# Verify all 64 positive cases in default conformance mode (DCT PSNR >= 55 dB, non-DCT exact)
python verify.py out

# Concise one-line-per-case summary
python verify.py out --summary

# Verify tiny synthetic bringup cases first, then specific Kodak / edge-case / gap tests
python verify.py out --case 29 --case 30
python verify.py out --case 01 --case 02 --case 03

# Check only .astc files or only .png files
python verify.py out --astc-only --case 01
python verify.py out --png-only --case 01

# Optional strict bit-exact verification (requires 0-byte / 0-pixel diff everywhere)
python verify.py out --strict

# Negative / must-reject suite (40 non-conformant .ktx2 files + valid controls in corpus/invalid/)
# Optional flags: --keep-temp, --temp-dir <path>, --memory-mb <MiB>, --no-control
# Run on BOTH Debug and Release builds! (On POSIX, pass --memory-mb 0 for ASan/TSan/MSan or 64-bit Go/JVM/.NET/Lean 4 libleanshared.so.)
python verify.py --invalid --list
python verify.py --invalid --cmd "<decoder_binary> {input} {out_dir}"
python verify.py --invalid --cmd "<decoder_asan_binary> {input} {out_dir}" --memory-mb 0 --temp-dir out/invalid_debug

# Synthetic stress corpus (2,464 files / 8,469 images, bit-exact SHA-256)
python corpus/synthetic_stress/verify_stress.py --cmd "<decoder_binary> {input} {out_dir}" --summary --strict
# Retain decoded stress outputs in a chosen directory for post-failure inspection:
python corpus/synthetic_stress/verify_stress.py --cmd "<decoder_binary> {input} {out_dir}" --temp-dir out/stress_debug --strict

# Optional extended sharded stress corpus (10,000 files / 23,186 images; --shard 0 hits 267/267 alone)
python corpus/extended_stress/verify_extended.py --shard 0 --cmd "<decoder_binary> {input} {out_dir}" --summary --strict
```

Exit code `0` means all checked cases passed; exit code `1` means one or more checks failed; exit code `2` indicates usage/path error.

---

## 7. Optional: Spec Feedback & Pain-Points Report (`SPEC_FEEDBACK.md`)

If you encounter any ambiguity, missing detail, typo, or friction point while implementing a decoder from `spec/`, feel free to log it in `SPEC_FEEDBACK.md` (at the repository root) so we can continue refining the specifications. Useful items to note include:

- Encountered an ambiguity, typo, or contradiction within or across `spec/*.md` documents;
- Found a missing constant, table, bit-width, endianness, clamping, sign-extension, or tie-breaking rule;
- Hit an underspecified edge case (e.g., odd dimensions, `1x1` mip levels, small-mip fallback, unprimed vs. primed stripes, empty Zstd side sections, sRGB vs. linear alpha, deblocking order);
- Had to **soldier through, guess, trial-and-error, or reverse-engineer behavior** by inspecting `corpus/ktx2/` or `corpus/ref/` binary outputs; or
- Struggled with any external-standard boundary (Khronos ASTC LDR, KTX 2.0, RFC 8878 Zstd) where a short note or table in `spec/` would have saved significant time; or
- Found **any missing detail in `spec/` that prevented `--strict` bitwise-exact matching** (even when default conformance mode already passed) — clearly categorize each item as either a **Conformance Gap** or a **Bit-Exactness Gap** using the template below.

If everything in a given area was completely clear and worked on the first try, briefly note that too so spec authors know which sections are already rock-solid.

### Suggested Template for `SPEC_FEEDBACK.md`

Use this structure for every logged item:

```markdown
# XUASTC LDR Specification Feedback & Pain-Points Report

## Summary
- Decoder language & verify.py result (conformance / --strict, cases passed)
- Overall spec self-sufficiency rating (1–5) and top 3 pain points

## Issues & Friction Points

### Issue 1: <Short descriptive title>
- **Category:** Conformance Gap (blocked default conformance pass) | Bit-Exactness Gap (passed conformance, blocked `--strict` 0-diff goal)
- **Severity:** Blocker | Ambiguous | Minor / Polish | External-Standard Friction
- **Spec file & section:** `spec/<filename>.md` — `<Section Heading>` (and line number if helpful)
- **What was unclear, missing, or contradicted:**
  <Exact description of the problem and why it caused a bug or uncertainty>
- **How you figured it out / worked around it:**
  <Which corpus test case(s) (e.g. `03_4x4_zstd_s2_nodct`, `10_6x6_hybrid_s4_q40_odd`) revealed the issue and how you resolved it>
- **Suggested concrete fix:**
  <Exact wording, formula, constant, or table that should be added or corrected in `spec/`>

## What Worked Smoothly
- <List spec sections / self-checks (e.g. FNV-1a priming hash, Appendix 1–3 tables) that were clear and unambiguous>
```

