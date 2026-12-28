# XUASTC LDR Specification Index

This directory contains the official normative specifications and companion technical guides for **XUASTC LDR** (4×4 through 12×12), KTX2 packaging, and in-loop deblocking.

## Recommended Reading Order

Read these documents in order when implementing a clean-room decoder:

1. **[`XUASTC-LDR.md`](XUASTC-LDR.md)** — High-level overview and map of the XUASTC LDR format and its sub-specifications.
2. **[`XUASTC-LDR-Container-and-KTX2.md`](XUASTC-LDR-Container-and-KTX2.md)** — Decoder-facing summary of the KTX2 header, Level Index, 12-byte Seek Table (SGD), 44-byte Data Format Descriptor (DFD), level dimensions, and `DeblockFilterID` key/value metadata.
   - Companion deep-dive: **[`KTX2-File-Format-Support-Technical-Details.md`](KTX2-File-Format-Support-Technical-Details.md)** (see §7 *XUASTC LDR 4x4-12x12*, DFD fields, and Key/Value fields).
3. **[`XUASTC-LDR-log_astc_block-Structure.md`](XUASTC-LDR-log_astc_block-Structure.md)** — The logical ASTC block representation (`log_astc_block`), constants, valid XUASTC LDR block subset, and mapping to 128-bit physical ASTC blocks.
   - Companion quick-references:
     - **[`ASTC-LDR-Decode-Notes.md`](ASTC-LDR-Decode-Notes.md)** — Crisp 2-page Khronos ASTC LDR cheat sheet (XUASTC LDR subset boundaries, BISE trit/quint interleaving, weight `v > 32 ? v + 1 : v`, `hash52` small-block rule, bilinear weight infill, sRGB v1.4 vs. linear `decode_unorm8` interpolation, and void-extent blocks).
     - **[`ASTC-Physical-Packing-Guide.md`](ASTC-Physical-Packing-Guide.md)** — Self-contained bit-level 128-bit physical ASTC block packing guide (11-bit block mode table, canonical 5-trit / 3-quint BISE tables, and exact `m_ISE_to_val` endpoint/weight unquantization tables).
4. **[`XUASTC-LDR-Range-Coding.md`](XUASTC-LDR-Range-Coding.md)** — Normative specification of the 32-bit unsigned arithmetic/range coder (`arith_dec`), binary models, multi-symbol models, truncated binary, and Gamma contexts.
5. **[`XUASTC-LDR-Specification.md`](XUASTC-LDR-Specification.md)** — Core XUASTC LDR specification covering the System Header, Full Zstd profile (syntax 2), block modes (`SOLID`, `RAW`, `REUSE`, `RUN`), BISE endpoint/weight decoding, DPCM prediction, and the three normative appendices (with FNV-1a self-check hashes and optional plain-ASCII hex mirrors in [`tables/README.md`](tables/README.md)):
   - Appendix 1: Unique 2–3 subset partition pattern index → 10-bit ASTC partition seed tables
   - Appendix 2: Encoded XUASTC LDR configuration ("trial mode") table generator
   - Appendix 3: Reuse `(dx, dy)` delta table
6. **[`XUASTC-LDR-Arithmetic-Profile.md`](XUASTC-LDR-Arithmetic-Profile.md)** — Full Arithmetic (syntax 0) and Hybrid (syntax 1) profile headers, side streams, model definitions, and block decoding flow.
7. **[`XUASTC-LDR-Stripes.md`](XUASTC-LDR-Stripes.md)** — Striped and primed level containers (syntaxes 3, 4, and 5), stripe edge & seam rules, integer-exact Model Priming prior tables (`g_prior_weights[94]` FNV-1a `0x0C1BFD9549D99B63` + plain-ASCII mirror in `tables/`), and the FNV-1a primed-model self-check (`0xAD08C07FA7083F41`).
8. **[`XUASTC-LDR-Endpoint-Conversion-for-DPCM-Prediction.md`](XUASTC-LDR-Endpoint-Conversion-for-DPCM-Prediction.md)** — Normative, bit-exact integer `convert_endpoints_across_cems()` algorithm, blue contraction helpers, `g_quantize_tables_preserve2`, `g_base_ofs_nudges`, tie-breaking rules, and 3 FNV-1a self-check hashes.
9. **[`XUASTC-LDR-Weight-Grid-DCT.md`](XUASTC-LDR-Weight-Grid-DCT.md)** — Weight-grid 2D DCT symbol decoding, zigzag order, adaptive quantization (`compute_level_scale`, `get_max_span_len`, `g_scale_quant_steps[12]` FNV-1a `0x90AE677C3E4599FC`), JPEG table sampling (`g_baseline_jpeg_y[8][8]` FNV-1a `0xAEB6596209AF0419`), 2D IDCT (649-entry `float32` basis FNV-1a `0x9584B56E5C46B7D1` + plain-ASCII mirror in `tables/`), and conformance accuracy rules.
10. **[`Shader-and-In-Loop-Deblocking.md`](Shader-and-In-Loop-Deblocking.md)** — In-loop deblocking filter: `DeblockFilterID` key parsing and the exact 5-tap integer CPU reconstruction filter (plus GPU shader reference).
11. **[`XUASTC-LDR-Threaded-Transcoding.md`](XUASTC-LDR-Threaded-Transcoding.md)** — Informative notes on parallel stripe/level decoding.

## Optional Plain-ASCII Machine-Readable Tables (`spec/tables/`)

All normative data tables remain intact inline in the Markdown specifications above. For convenience, **[`tables/README.md`](tables/README.md)** also provides verified plain-ASCII `.hex.txt` mirrors (Appendices 1–3, 649-entry `float32` IDCT basis, and `g_prior_weights[94]`) that convert directly to binary or C/Rust/C#/Python arrays via standard Unix tools (`xxd -r -p` → `.bin` → `xxd -i`) and can be verified anytime with `python verify.py --verify-tables`.

## External Standards Referenced

The documents in `spec/` are verbatim copies of the official specification pages; wiki-style cross-links inside them omit the `.md` suffix (and some informative links point to non-normative companion pages such as usage guides or HDR specs), while **every normative XUASTC LDR table and algorithm is included inline in `spec/`**.

For the three underlying public industry standards — **physical 128-bit ASTC block packing and ASTC LDR texel decoding** (Khronos ASTC Data Format Specification), **KTX 2.0 binary container layout**, and **RFC 8878 Zstandard framing** — `spec/` intentionally omits full out-of-scope sections (such as 3D/HDR ASTC, general KTX2 formats, and Zstd frame/block parsing internals — decoders should use an off-the-shelf Zstd library's standard public API), while including **self-contained companion guides and binary layout tables covering 100% of the 2D XUASTC LDR subset**: [`ASTC-Physical-Packing-Guide.md`](ASTC-Physical-Packing-Guide.md), [`ASTC-LDR-Decode-Notes.md`](ASTC-LDR-Decode-Notes.md), the KTX2 Header / Level Index / Seek Table / DFD / KVD layouts in [`XUASTC-LDR-Container-and-KTX2.md`](XUASTC-LDR-Container-and-KTX2.md), and the Zstd public-API budget & checksum requirements in [`XUASTC-LDR-Specification.md`](XUASTC-LDR-Specification.md). The public Khronos ASTC / KTX 2.0 / RFC 8878 specifications remain the upstream normative authorities; if you encounter any deltas or ambiguities, log them in `SPEC_FEEDBACK.md`.

- **Khronos ASTC LDR Specification** (Khronos Data Format Specification v1.3/v1.4, ASTC chapter):
  - **Note for Stage 3:** ASTC endpoint unquantization (`m_ISE_to_val`) and weight unquantization (`[0, 64]`, including the `v > 32 ? v + 1 : v` transfer step) are required inside the **XUASTC bitstream decoder itself** (for `convert_endpoints_across_cems()`, `g_quantize_tables_preserve2`, `m_ISE_to_rank`/`m_rank_to_ISE`, `get_max_span_len()`, and DCT `m_val_to_ise`), not only when decoding `.astc` blocks to PNG pixels.
  - Physical 128-bit ASTC block layout (11-bit block mode, partition/CEM header, interleaved BISE encoding of endpoints and bit-reversed weights, 2-bit dual-plane CCS, LDR void-extent blocks)
  - 10-bit partition hash (`hash52` / `select_partition`, including `small_block = (bx * by < 31)` coordinate shift), LDR CEM color decoding, bilinear weight grid infill, and sRGB vs. linear LDR texel interpolation (see [`ASTC-LDR-Decode-Notes.md`](ASTC-LDR-Decode-Notes.md) for the exact `SRGB8` vs. `LDR8` expansion and `--strict` alpha detail)
  - 16-byte `.astc` file header (`0x13 0xAB 0xA1 0x5C`, block dim x/y/z, 24-bit image dim x/y/z)
- **Khronos KTX 2.0 Specification** (v2.0.4):
  - 80-byte KTX2 file header, 24-byte Level Index entries, DFD binary layout, and Key/Value Data padding
- **Zstandard (IETF RFC 8878)**:
  - Standard Zstd frame decompression for Full Zstd (syntaxes 2 & 5) and Hybrid side streams (syntaxes 1 & 4). Use a tested, off-the-shelf RFC 8878 Zstd library via its standard public API (e.g. `ZSTD_getFrameContentSize()` + one-shot `ZSTD_decompressDCtx()` / `ZSTD_decompress()`) — do **not** hand-parse Zstd frame headers or hand-roll custom streaming `realloc` loops.
