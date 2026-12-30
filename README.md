# XUASTC LDR Specification & Conformance Suite

A self-contained, public-ready specification and conformance test corpus for building and verifying independent, clean-room **XUASTC LDR** (4×4 through 12×12) `.ktx2` decoders.

> **Official Implementation:** Looking for the full C++ / C / WebAssembly / Python encoder & transcoder, safe-Rust & pure-C# XUASTC LDR decoder ports, CLI tools, or documentation? Visit the main **[Basis Universal repository](https://github.com/BinomialLLC/basis_universal)** ([Wiki](https://github.com/BinomialLLC/basis_universal/wiki) · [XUASTC LDR Overview](https://github.com/BinomialLLC/basis_universal/wiki/XUASTC-LDR) · [Live WebGL Demos](https://binomial.biz/)).

- **Zero decoder/encoder source code** — pure normative specifications, conformance test vectors, reference outputs, and a zero-dependency Python 3 verifier.
- **Clean, public-safe corpus** — **64 positive `.ktx2` conformance cases** (`267/267` bitstream & container coverage buckets: 28 natural-image Kodak cases `01`–`28` encoded strictly from the [Kodak Lossless True Color Image Suite](https://r0k.us/graphics/kodak/) `kodim01.png`–`kodim24.png`, 5 tiny programmatic synthetic bringup patterns `29`–`33`, 10 targeted container/codec edge-case tests `34`–`43`, and 21 targeted coverage-gap vectors `44`–`64`), **40 negative must-reject `.ktx2` files** (`corpus/invalid/inv_01`–`inv_40`), **18 standalone physical `.astc` unit vectors** (`corpus/astc_unit/`), a **2,464-file synthetic stress corpus** (`corpus/synthetic_stress/`, 8,469 images), and an optional **10,000-file sharded extended stress corpus** (`corpus/extended_stress/`, 23,186 images).
- **Cross-checked reference outputs** — every `.astc`, `*_rgba.png`, and `*_deblock.png` reference file has been verified bit-for-bit identical across the official [Basis Universal](https://github.com/BinomialLLC/basis_universal) C++, Rust, and C# reference decoders (plus independent clean-room decoders).

---

## Repository Layout

| Path | Contents |
|---|---|
| [`AGENTS.md`](AGENTS.md) | Concise AI-agent entry point: exact reading order, 5 incremental verification gates, and top high-frequency pitfalls |
| [`DECODER_INSTRUCTIONS.md`](DECODER_INSTRUCTIONS.md) | Clean-room implementation guide, staged roadmap, Debug + Release testing gate, master rejection-rule index, and optional bit-exactness recipe |
| [`spec/`](spec/) | 12 official XUASTC LDR / KTX2 / deblocking specifications + [`ASTC-LDR-Decode-Notes.md`](spec/ASTC-LDR-Decode-Notes.md) & [`ASTC-Physical-Packing-Guide.md`](spec/ASTC-Physical-Packing-Guide.md) companion guides + optional plain-ASCII [`spec/tables/`](spec/tables/) hex mirrors for Appendices 1–3, IDCT basis, and priming prior weights (see [`spec/README.md`](spec/README.md)) |
| [`corpus/astc_unit/`](corpus/astc_unit/) | 18 standalone physical `.astc` → `_rgba.png` unit vectors + `manifest.json` for Stage 2 ASTC LDR decoder validation in isolation (`verify.py --astc-unit`) |
| [`corpus/ktx2/`](corpus/ktx2/) | 64 positive XUASTC LDR `.ktx2` conformance test files (`01`–`64`, `267/267` coverage buckets: 28 Kodak + 5 synthetic bringup + 10 container/codec edge-case + 21 targeted coverage-gap tests) |
| [`corpus/invalid/`](corpus/invalid/) | 40 non-conformant `.ktx2` files (`inv_01`–`inv_40`) + `manifest.json` that decoders MUST cleanly reject without panicking, crashing, or OOMing (`verify.py --invalid`, with positive control checks) |
| [`corpus/ref/`](corpus/ref/) | Reference outputs per case: `L<level>_Y<layer>_F<face>.astc`, `*_rgba.png` (deblock OFF), and `*_deblock.png` (deblock ON when `DeblockFilterID == 1`) |
| [`corpus/synthetic_stress/`](corpus/synthetic_stress/) | 2,464 synthetic `.ktx2` files (`8,469` images, `6.75 MiB` zip) + `hashes.tsv` + `verify_stress.py` for broad `--strict` cross-profile stress testing |
| [`corpus/extended_stress/`](corpus/extended_stress/) | *(Optional)* 10,000 synthetic `.ktx2` files (`23,186` images, `10` sharded ZIPs totaling `14.83 MiB`, `267/267` coverage buckets on `shard_00` alone and combined) + `shards/*.tsv.gz` + `verify_extended.py` |
| [`corpus/traces/`](corpus/traces/README.md) | Machine-readable JSONL per-block decoder state traces (`10` files, all 6 syntaxes `s0`–`s5` / all 3 profiles) & intermediate DCT math traces (`8` files: adaptive quant, dequantized coeffs, IEEE-754 `f32` IDCT hex, reconstructed weights) + [`README.md`](corpus/traces/README.md) & `verify_traces.py` for fast bringup & pinpointing exact diverging blocks |
| [`corpus/manifest.json`](corpus/manifest.json) | Machine-readable manifest with parameters, per-level stream metadata, and SHA-256 digests for every positive `.ktx2` and reference file |
| [`verify.py`](verify.py) | Zero-dependency Python 3 verification tool (stdlib only; supports positive conformance, `--strict`, `--astc-unit`, `--invalid`, and `--verify-tables`) |
| [`proofs/`](proofs/README.md) | *(Optional)* Zero-dependency **Lean 4 (`v4.37.1`)** formal proof suites: [`proofs/XuastcProofs/`](proofs/README.md) (`85` public spec theorems, `bash proofs/check.sh`) and standalone reusable proof contracts & boundary tests in **[`proofs/portable/`](proofs/portable/README.md)** (`XuastcLaws`: `141` public theorems + `47` audited definitions + `4` examples + [`AGENTS.md`](proofs/portable/AGENTS.md), zero decoder source, `0` `sorry`, `0` `native_decide`; helpful for Lean and non-Lean implementers alike, never replacing `verify.py`) |
| [`LICENSE`](LICENSE), [`NOTICE`](NOTICE) | Apache 2.0 license and Kodak / standards attribution |

---

## Quick Start

1. Read [`DECODER_INSTRUCTIONS.md`](DECODER_INSTRUCTIONS.md) and [`spec/README.md`](spec/README.md).
2. Inspect the 64 positive test cases (and 40 negative cases):
   ```bash
   python verify.py --list
   python verify.py --invalid --list
   python verify.py --verify-tables
   ```
3. Implement your decoder in any language and emit outputs into `out/<case_id>/`:
   - `L<level>_Y<layer>_F<face>.astc`
   - `L<level>_Y<layer>_F<face>_rgba.png`
   - `L<level>_Y<layer>_F<face>_deblock.png` (when `DeblockFilterID == 1`)
4. Validate in **both Debug (overflow checks / sanitizers enabled) and Release** builds against `corpus/astc_unit/` (Stage 2), `corpus/ref/` (64 positive cases), `corpus/invalid/` (40 negative must-reject cases), and `corpus/synthetic_stress/` (2,464 stress cases; optional 10,000-file sharded suite in `corpus/extended_stress/`):
   ```bash
   # Stage 2: validate standalone physical .astc -> _rgba.png decoder (18 unit vectors;
   # write outputs as out_unit/<unit_id>_rgba.png or out_unit/<unit_id>/L0_Y0_F0_rgba.png)
   python verify.py out_unit --astc-unit --strict --summary

   # Default conformance check (non-DCT exact; DCT non-weight ASTC fields exact & PSNR >= 55 dB)
   python verify.py out

   # Check tiny synthetic bringup cases first, then Kodak cases
   python verify.py out --case 29 --case 30
   python verify.py out --case 01 --case 02 --case 03

   # Optional bit-exact verification (catches FMA contraction & separable IDCT on case 46)
   python verify.py out --strict

   # Negative / must-reject conformance suite (40 non-conformant .ktx2 files + valid controls)
   python verify.py --invalid --cmd "<decoder_binary> {input} {out_dir}"

   # Synthetic stress corpus (2,464 files / 8,469 images, bit-exact SHA-256)
   python corpus/synthetic_stress/verify_stress.py --cmd "<decoder_binary> {input} {out_dir}" --summary --strict

   # Optional extended sharded stress corpus (10,000 files / 23,186 images; --shard 0 hits 267/267 alone)
   python corpus/extended_stress/verify_extended.py --shard 0 --cmd "<decoder_binary> {input} {out_dir}" --summary --strict
   ```
5. *(Optional)* Log any specification ambiguity, missing detail, or pain point you encountered in `SPEC_FEEDBACK.md` (see [`DECODER_INSTRUCTIONS.md`](DECODER_INSTRUCTIONS.md#7-optional-spec-feedback--pain-points-report-spec_feedbackmd)).

### Two-Tier Goal: Conformance vs. Bitwise-Exact Decoding

- **Tier 1 — Spec Conformance (Spec Requirement):** **Bitwise-exact decompression is not required** by the XUASTC LDR specification. Non-DCT levels are purely integer and must match byte-for-byte in `.astc` output; DCT-coded levels may differ slightly in floating-point 2D IDCT rounding as long as the quality difference vs. the reference decoder is negligible (roughly on the order of ~0.01–0.1 dB; default `verify.py` checks direct **PSNR ≥ 55.0 dB** vs. `corpus/ref/`, configurable via `--min-psnr`).
- **Tier 2 — Bitwise-Exact Decoding (Explicit Engineering Goal):** Reaching **100% bitwise-exact (`verify.py --strict`, 0-diff)** decoding is an explicit engineering goal of this kit even though it is not required by the spec. See [`DECODER_INSTRUCTIONS.md`](DECODER_INSTRUCTIONS.md#5-engineering-goal-optional-for-conformance-how-to-achieve-bitwise-exact-decompression) for the exact recipe.

---

## Corpus Coverage Summary (64 Positive + 40 Negative + 18 `astc_unit` + 2,464 Stress + Optional 10,000 Extended)

- **5 tiny synthetic bringup cases (`29`–`33`, `64`–`100` blocks each):** solid quadrants (`4x4` `s0`), smooth RGB gradient (`4x4` `s0`), geometric bars + gradient (`6x6` `s4` `Q=80`), 4-quadrant RGBA + 2 stripes + deblock (`8x8` `s5` `Q=70`), and color bars + gradient + deblock (`12x12` `s3` `Q=60`) — ideal for initial decoder bringup before tackling full Kodak photos
- **10 targeted container & codec edge-case tests (`34`–`43`):** 2D texture array (`layerCount=3` with mips, mixed `s3`/`s4`), mipmapped cubemap (`faceCount=6`, `s5`), legacy `supercompressionScheme = 1` (`8`-byte seek table, `s2`), 60-byte 2-sample DFD (`s0`), `DeblockFilterID` / `kvdByteLength == 0` edge cases, KTX2-vs-stream dimension crop precedence (`10x10` vs. `12x12`), unprimed multi-stripe Syntax 4, DCT extreme/half-step qualities (`Q = 0.5`, `100.0`, `12.5`), and Zstd `Content_Checksum_Flag = 1`
- **21 targeted coverage-gap vectors (`44`–`64`, bringing `corpus/ktx2/` to `267/267` coverage buckets):** unstriped `s0` model halving (`44`, 36,864 blocks triggering multi-symbol `>= 32768` & binary `>= 8192` + `bit0_count == bit_count` fixup), all 64/64 `(src_cem, dst_cem)` endpoint-conversion pairs + zero-sum nudges (`45`), `--strict` IDCT summation-order / FMA sensitivity (`46`, 64 legal 6×6 DCT planes), Zstd DCT magnitudes `255` & `256` (`47`), maximum Zstd `RUN = 64` blocks (`48`), maximum `16`-stripe containers across `s3`, `s4`, and `s5` (`49`–`51`), a `> 1 MiB` uncompressed Zstd side section (`52`, `2304×2304` `8×8` `s5`, `1,108,080` B decompressed side stream), non-BT.709 `colorPrimaries = 4` (BT.2020) KTX2 DFD (`53`), all remaining stripe counts `S = 4, 7, 9..15` including `5×5` `R = 4` seam granularity (`54`–`62`), `RUN > 64` (`63`), and DCT AC zero-runs `32..61` & `62` plus `kvd_pad == 0` (`64`)
- **40 negative must-reject cases (`corpus/invalid/inv_01`–`inv_40`):** truncated `sgdPadding`, invalid Zstd XXH64 checksum, oversized 2 GiB declared FCS (both mismatched header & small valid header), `levelCount = 33`, oversized `65535×65535` / `layerCount = 70000`, non-canonical LEB128 varint, seek-table slice outside level, stripe seam violation, unknown-FCS Zstd frame, non-zero `sgdPadding`, single-fault `layerCount = 65536`, bad `0xAF` sync marker, unread Syntax 5 side-stream byte, `RUN` past row end, `REUSE_LEFT` targeting a `SOLID` block, mismatched Syntax 5 stripe headers, non-zero Zstd `Dictionary_ID`, non-conformant arithmetic `get_bits(16)` `v >= 2^16` / divide-by-zero trigger (`inv_19`), invalid KTX2 DFD `transferFunction = 99` (`inv_20`), DCT AC run landing on grid end (`inv_21`) & `run = 65` (`inv_22`), DCT `q = 0` / `201` (`inv_23`–`inv_24`), `RUN` at `(0,0)` (`inv_25`), DPCM from `SOLID` / delta index `32` / above-image OOB (`inv_26`–`inv_28`), empty TM / partition hash slots (`inv_29`–`inv_30`), aggregate Zstd sum over budget & FCS size mismatch (`inv_31`–`inv_32`), duplicate KVD key / non-zero KVD padding / `4,097` KVD entries (`inv_33`–`inv_35`), non-square cubemap & illegal `5×6` DFD block size (`inv_36`–`inv_37`), Syntax 3 reserved flags, Syntax 4 offset past end, and Syntax 5 33-bit LEB128 overflow (`inv_38`–`inv_40`)
- **2,464-file synthetic stress corpus (`corpus/synthetic_stress/`):** 176 files × all 14 block sizes (`8,469` images, `511,215` ASTC blocks) covering every `(block_size, syntax 0..5)` cell, `368` L1+ non-arithmetic mips, `21` DCT Q values, arrays/cubemaps/odd dims, and deblock ON/OFF (`verify_stress.py`)
- **18 standalone physical ASTC unit vectors (`corpus/astc_unit/`):** all 14 block sizes, all 87 legal XUASTC `(gw, gh)` grids, all 8 LDR CEMs in sRGB & linear, 1–3 subsets (small & large), heterogeneous multi-CEM (`extra_cem_bits > 0`), dual-plane CCS `0..3`, void-extent, all 12 weight & 17 endpoint BISE ranges, and odd-dimension crop
- **All 14 ASTC LDR block sizes:** `4x4`, `5x4`, `5x5`, `6x5`, `6x6`, `8x5`, `8x6`, `10x5`, `10x6`, `8x8`, `10x8`, `10x10`, `12x10`, `12x12`
- **All 3 profiles & all 6 level syntaxes (`0..5`):**
  - Legacy v2.5-compatible: syntax `0` (Full Arithmetic), syntax `1` (Hybrid), syntax `2` (Full Zstd)
  - v3.0 Striped & Primed: syntax `3` (Striped/Primed Arithmetic, including 6-stripe primed and 5-stripe unprimed), syntax `4` (Striped/Primed Hybrid, including primed & unprimed multi-stripe), syntax `5` (Striped Full Zstd, 5-stripe)
- **Weight-Grid DCT ON & OFF** across all 3 profiles, spanning `Q = 0.5, 1, 10, 12.5, 20, 30, 40, 45, 50, 55, 60, 65, 70, 75, 80, 88.5, 90, 100.0` (including DCT off)
- **Mipmapped (full chains down to `1x1` with small-mip arithmetic fallback), non-mipmapped, 2D arrays, and cubemaps**
- **Color spaces & Kodak-only Alpha:** opaque sRGB RGB, opaque linear RGB, smooth Kodak-luminance RGBA, mixed 0/smooth/255 Kodak-luminance RGBA, and linear Kodak-luminance RGBA
- **Odd non-block-multiple dimensions:** `11x29`, `137x91`, `193x127`, `173x119`, `197x149`
- **In-Loop Deblocking ON (`DeblockFilterID = 1`) & OFF (`0`):** dual `*_rgba.png` + `*_deblock.png` references across `5x4`, `6x6`, `8x5`, `8x6`, `10x5`, `10x6`, `8x8`, `10x8`, `10x10`, `12x10`, and `12x12`

---

## License & Attribution

Licensed under the **Apache License, Version 2.0** (see [`LICENSE`](LICENSE) and [`NOTICE`](NOTICE)). Corpus cases `01`–`28` and `34`–`43` are derived exclusively from the Kodak Lossless True Color Image Suite (`kodim01`–`kodim24`), and cases `29`–`33`, `44`–`64`, `corpus/invalid/inv_01`–`inv_40`, `corpus/astc_unit/`, `corpus/synthetic_stress/`, and `corpus/extended_stress/` are programmatically generated Apache-2.0 test vectors.
