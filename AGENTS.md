# AGENTS.md — Quick-Start Guide for Implementing an XUASTC LDR + KTX2 Decoder

Start here before writing code. This repository contains the complete normative specifications, conformance vectors, negative conformance test cases, and a zero-dependency Python 3 verifier for implementing a standalone **XUASTC LDR (4×4–12×12) + KTX2** decoder in any language.

- **External Libraries Barrier — USE A TESTED LIBRARY for Zstandard AND PNG:** We are **not** clean-room specifying Zstandard (RFC 8878) or PNG (RFC 2083). **Use a tested, off-the-shelf Zstandard library** (via its standard public one-shot API — do **not** hand-parse Zstd headers or hand-roll custom streaming `realloc` loops) **and a tested, off-the-shelf PNG encoder library** (`libpng`, `stb_image_write`, `lodepng`, Rust `png`, Go `image/png`, etc. — do **not** hand-roll a PNG writer). Both are notoriously tricky to implement robustly in practice, and `verify.py` strictly checks every PNG chunk's RFC 2083 CRC32 and `> 1 MiB` Zstd side sections.
- For **KTX2** and **ASTC**, you only need the minimal, reliable **XUASTC LDR subset** documented in `spec/` (not a full general KTX 2.0 or Khronos ASTC implementation: KTX2 XUASTC LDR container layout, 8 LDR CEMs, 1–3 partitions, dual-plane on 1-partition blocks only, no 3D, no HDR).

---

## 1. What to Read First (Exact Reading Order)

All key XUASTC, KTX2, and ASTC LDR layouts and tables (plus Zstd public-API budget & checksum requirements) are documented directly inside `spec/`:

1. **[`DECODER_INSTRUCTIONS.md`](DECODER_INSTRUCTIONS.md)** — Required CLI/output layout (`L<level>_Y<layer>_F<face>.astc`, `*_rgba.png`, `*_deblock.png`), staged roadmap, conformance vs. bit-exactness tiers, and input validation checklist.
2. **[`spec/README.md`](spec/README.md)** — Index of all 14 specification documents.
3. **Stage 1 — KTX2 Container:**
   - [`spec/XUASTC-LDR-Container-and-KTX2.md`](spec/XUASTC-LDR-Container-and-KTX2.md) *(80B header, 24B Level Index, 44B DFD byte-offset tables, SGD seek table, and normative validation limits)*.
4. **Stage 2 — Physical ASTC LDR Packing, Unpacking & Pixel Decode:**
   - [`spec/ASTC-Physical-Packing-Guide.md`](spec/ASTC-Physical-Packing-Guide.md) *(11-bit block mode encode & decode pseudocode, 21-row ISE table, canonical interleaved BISE trit/quint packing, `pack_astc_block()` / `unpack_astc_block()`, and `m_ISE_to_val` `(B, C)` tables)*.
   - [`spec/ASTC-LDR-Decode-Notes.md`](spec/ASTC-LDR-Decode-Notes.md) *(XUASTC LDR subset, inline CEM 8–13 pseudocode, sRGB vs. linear UNORM8 formulas, unpacker validation checklist, and **13 FNV-1a 64-bit self-check hashes** in §8)*.
5. **Stages 3–5 — XUASTC Bitstream, Weight-Grid DCT & Deblocking:**
   - [`spec/XUASTC-LDR-log_astc_block-Structure.md`](spec/XUASTC-LDR-log_astc_block-Structure.md)
   - [`spec/XUASTC-LDR-Specification.md`](spec/XUASTC-LDR-Specification.md) *(Full Zstd profile, Zstd public-API size budget & XXH64 checksum, Appendices 1–3 with FNV-1a hashes — normative prose ends before Appendix 1 around line 1450; load `spec/tables/*.hex.txt` and `appendix1_partition_seed_counts.tsv` directly instead of reading/transcribing inline tables)*
   - [`spec/XUASTC-LDR-Range-Coding.md`](spec/XUASTC-LDR-Range-Coding.md)
   - [`spec/XUASTC-LDR-Arithmetic-Profile.md`](spec/XUASTC-LDR-Arithmetic-Profile.md)
   - [`spec/XUASTC-LDR-Stripes.md`](spec/XUASTC-LDR-Stripes.md) *(Striped syntaxes 3–5, model priming, `g_prior_weights[94]` hash `0x0C1BFD9549D99B63` + optional plain-ASCII hex mirror in `spec/tables/`, and primed-model hash `0xAD08C07FA7083F41`)*
   - [`spec/XUASTC-LDR-Endpoint-Conversion-for-DPCM-Prediction.md`](spec/XUASTC-LDR-Endpoint-Conversion-for-DPCM-Prediction.md) *(includes 3 FNV-1a self-check hashes incl. full `convert_endpoints_across_cems()` sweep `0x695EA8D22DB7FC63`)*
   - [`spec/XUASTC-LDR-Weight-Grid-DCT.md`](spec/XUASTC-LDR-Weight-Grid-DCT.md)
   - [`spec/Shader-and-In-Loop-Deblocking.md`](spec/Shader-and-In-Loop-Deblocking.md)
6. **Optional — Reusable Formal Proof Contracts & Boundary Tests (Any Language):**
   - **[`proofs/portable/README.md`](proofs/portable/README.md)** and **[`proofs/portable/AGENTS.md`](proofs/portable/AGENTS.md)** — Optional standalone Lean 4 proof contracts (`XuastcLaws`, `141` theorems + `47` audited definitions, zero decoder source) and language-agnostic boundary test ideas (cursor exact-fit, `get_bit()` odd-interval boundary, stripe ownership, `RUN` limits, BISE canonicalization, signed endpoint averaging). Lean implementers can import `proofs/portable` directly and fill in [`proofs/portable/IMPLEMENTATION_REPORT.md`](proofs/portable/IMPLEMENTATION_REPORT.md); non-Lean implementers can use the boundary table as property/unit tests. *(Optional — never replaces Gates 1–5.)*

---

## 2. Build & Verify Incrementally (5 Fast Gates)

Implement and verify one stage at a time instead of writing everything blind:

1. **Gate 1 — Stage 2 ASTC Self-Checks (seconds):**
   - Match all **13 FNV-1a 64-bit hashes** in [`spec/ASTC-LDR-Decode-Notes.md`](spec/ASTC-LDR-Decode-Notes.md) §8 (endpoint/weight `m_ISE_to_val`, `m_val_to_ise`, `m_rank_to_ISE`, canonical `trit_enc`/`quint_enc`, all 2,048 block modes, `select_partition` 4×4 & 6×6).
   - Decode the 18 standalone `.astc` vectors in `corpus/astc_unit/` and pass:
     ```bash
     python verify.py out_unit --astc-unit --strict --summary
     ```
2. **Gate 2 — Appendix Tables, Endpoint Conversion, Model Priming & IDCT Self-Checks:**
   - Verify Appendix 1–3 tables against their FNV-1a hashes (`0x1A87FC05B8555531` seeds + **`0x7919FB5FFFA79271`** 28-entry derived lookup index, `0x8370E037E598AFB0`, `0xAD1C5ED81CE55B1D`; optional plain-ASCII `.hex.txt` + `.tsv` files live in `spec/tables/`, convertible via `xxd -r -p` → `.bin` → `xxd -i` and verifiable with `python verify.py --verify-tables`).
   - Verify `g_quantize_tables_preserve2` (`0x3DA7C22028A4A715`), `g_base_ofs_nudges` (`0x7BF1F7515431988D`), and `convert_endpoints_across_cems()` (`0x695EA8D22DB7FC63`, [`spec/XUASTC-LDR-Endpoint-Conversion-for-DPCM-Prediction.md`](spec/XUASTC-LDR-Endpoint-Conversion-for-DPCM-Prediction.md)).
   - Verify `g_prior_weights[94]` (`0x0C1BFD9549D99B63`, standard basis `0xCBF29CE484222325`) and match the normative primed-model FNV-1a 64-bit hash **`0xAD08C07FA7083F41`** ([`spec/XUASTC-LDR-Stripes.md`](spec/XUASTC-LDR-Stripes.md)) before decoding striped `.ktx2` files *(note: primed-model hashing intentionally uses the 19-digit offset basis `1469598103934665603` / `0x14650FB0739D0383`, not the standard `0xCBF29CE484222325` used by the other 24 hashes!)*.
   - For bitwise-exact (`--strict`) DCT decoding, verify `g_scale_quant_steps[12]` (`0x90AE677C3E4599FC`), `g_baseline_jpeg_y[8][8]` (`0xAEB6596209AF0419`), and the 649-entry `float32` IDCT basis (`0x9584B56E5C46B7D1`, standard basis `0xCBF29CE484222325`, [`spec/XUASTC-LDR-Weight-Grid-DCT.md`](spec/XUASTC-LDR-Weight-Grid-DCT.md#the-reference-transcoders-idct)) before decoding DCT blocks.
3. **Gate 3 — Positive Conformance Corpus (`64` `.ktx2` cases, `267/267` coverage buckets, Debug & Release):**
   - Start with the tiny synthetic bringup cases (`python verify.py out --case 29 --case 30`), and if any syntax (`s0`–`s5`) or DCT weight diverges, use the machine-readable per-block state & DCT intermediate traces in **[`corpus/traces/README.md`](corpus/traces/README.md)** (4–256 block traces across all 3 profiles with exact range-coder/cursor checkpoints and IEEE-754 `f32` DCT/IDCT hex) to pinpoint the exact first diverging block or coefficient. Then run all 64 cases (including targeted coverage-gap cases `44`–`64` covering model halving, all 64 CEM pairs, IDCT order/FMA, DCT mag `256`, `RUN = 64` & `> 64`, DCT AC runs `32..62`, all stripe counts `1..16` with `R = 4` seams, a `> 1 MiB` uncompressed Zstd side section, and non-BT.709 `colorPrimaries = 4` DFD):
     ```bash
     python verify.py out --strict --summary
     ```
   - Run Gates 1, 3, and 4 on **both Debug (integer overflow checks / fail-closed sanitizers enabled) and Release** builds (see [`DECODER_INSTRUCTIONS.md`](DECODER_INSTRUCTIONS.md#mandatory-debug--release-testing-gate) for exact ASan+UBSan `-fno-sanitize-recover=all`, Valgrind, and Go `-race` commands).
4. **Gate 4 — Negative Conformance Suite (`40` non-conformant `.ktx2` files + valid controls):**
   ```bash
   python verify.py --invalid --cmd "<decoder_binary> {input} {out_dir}" --summary
   ```
   Every malformed file must be rejected cleanly with a non-zero exit code (no exit `0`, panic, crash, divide-by-zero, hang, or OOM), and both valid controls must exit `0`. *(On POSIX, `--memory-mb 256` uses `RLIMIT_AS`; pass `--memory-mb 0` for ASan/TSan/MSan or runtimes with large virtual-memory reservations such as 64-bit Go, JVM, .NET, or Lean 4 `libleanshared.so`.)*
5. **Gate 5 — Synthetic Stress Corpus (`2,464` `.ktx2` files / `8,469` images, `--strict`):**
   ```bash
   python corpus/synthetic_stress/verify_stress.py --cmd "<decoder_binary> {input} {out_dir}" --summary --strict
   ```
   *(Or use `--tsv` for millisecond batch verification across all 2,464 files; see [`corpus/synthetic_stress/README.md`](corpus/synthetic_stress/README.md). Optional 10,000-file sharded stress corpus: [`corpus/extended_stress/README.md`](corpus/extended_stress/README.md).)*

---

## 3. High-Frequency Implementation Pitfalls

1. **Unsigned underflow in ASTC weight infill:** Write `w00 = 16 + w11 - fs - ft` (never `16 - fs - ft + w11`, which underflows whenever `fs + ft > 16`).
2. **ASTC sRGB alpha & linear UNORM8:** In sRGB mode, expand **all 4 channels (R, G, B, and A)** as `(c << 8) | 0x80` and take `interp16 >> 8` (Khronos DFS v1.4 §23.18.1). In linear mode, expand all 4 channels as `(c << 8) | c` and take `interp16 >> 8` (`decode_unorm8`).
3. **ASTC weight step-up & `select_partition`:** Always apply `if v > 32: v += 1` to unquantized weights (`[0..63]` → `[0..64]`). In `select_partition`, test `(seed & 1)` for the `sh1`/`sh2` swap and `(seed & 2)` for `4` vs. `5`, and apply `small_block = (bw * bh < 31)`.
4. **External Libraries Barrier (Zstd & PNG):** Use a **tested, off-the-shelf Zstd library** via its standard public API (`ZSTD_getFrameContentSize()` + reused `ZSTD_decompressDCtx()` / `ZSTD_decompress()`) and a **tested, off-the-shelf PNG library** (`libpng`, `stb_image_write`, Rust `png`, Go `image/png`, etc.) — do **not** hand-parse Zstd headers, hand-roll custom streaming `realloc` loops, or hand-roll a PNG writer (`verify.py` strictly verifies every PNG chunk's RFC 2083 CRC32!). Cross-check `ExpectedLayout` before Zstd allocation, reject unknown-FCS frames, enforce `<= num_blocks * (1024 or 576)` and `<= INT32_MAX`, and ensure trailing XXH64 checksums are verified *(Rust `ruzstd` requires explicit `get_checksum_from_data() == get_calculated_checksum()`; streaming readers must drain frames to EOF)*. Also bounds-check KTX2 offsets before reading `sgdPadding`.
5. **Container & block invariants:** Stripe magic is **`0x54`** (syntax 5 has a 3-byte header with no `flags` byte); enforce `file_size <= UINT32_MAX`, `pixelWidth/Height <= 16384`, `levelCount <= min(16, max_mips)`, `layerCount <= 65535`, and `blocks <= 2^24`; when block counts match, **KTX2 level dimensions take precedence** for final cropping and `.astc` headers; on 100% of valid XUASTC LDR blocks, `extra_cem_bits == 0` (Stage 2 `corpus/astc_unit/` also tests general heterogeneous multi-CEM with `extra_cem_bits > 0`, where `extra_cem_bits` sits below weights and 2-bit `CCS` sits below `extra_cem_bits`).
6. **Zero-FMA disassembly check (Tier 2 `--strict`, any compiled/JIT language):** Build (or JIT-dump) a Release target with hardware FMA enabled on the ISA (x86-64 AVX2+FMA3, ARM64, etc.) and inspect **your own** DCT/IDCT object file, package, or methods (`objdump`/`llvm-objdump`/`dumpbin`/`go tool objdump`/`DOTNET_JitDisasm`/`-XX:+PrintAssembly`) to verify **0 FMA instructions** leaked into the `float32` DCT path (see [`DECODER_INSTRUCTIONS.md`](DECODER_INSTRUCTIONS.md#5-engineering-goal-optional-for-conformance-how-to-achieve-bitwise-exact-decompression) §5 item 5).
7. **Divide-by-zero safety on non-conformant inputs:** In the range coder, if `get_bits(n)` latches `error = true` on `v >= 2^n` without renormalizing, short-circuit on `error` (and guard `length == 0` / `scale == 0`) at every range-coder entry point so subsequent `get_bits(16)` calls never shift `length >>= 16` to `0` (`SIGFPE`, tested by `inv_19`) or infinite-loop in `renorm()`. Also validate `(bw, bh)` before dividing, store BISE `levels` (`2..256`) in `u16`+ (never `u8`), and clamp `q >= 1.0f` / `span >= 14.0f` in DCT.

*(If you spot an ambiguity or gap in any specification while implementing a decoder, optional feedback notes are welcome in `SPEC_FEEDBACK.md`.)*
