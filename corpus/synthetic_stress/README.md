# Synthetic XUASTC LDR KTX2 Stress Corpus

A 100% programmatically generated, Apache-2.0 licensed stress-test corpus of **2,464** compact XUASTC LDR `.ktx2` files (**8,469** decoded images, **511,215** ASTC blocks) engineered to exercise broad cross-product combinations of block sizes (`4x4`–`12x12`), syntaxes (`s0`–`s5`), mipmap chains (`>64` and `<=64` blocks), priming, stripes (up to `8`), DCT qualities, odd dimensions, arrays/cubemaps, and deblocking.

> **Complementary Scope:** This suite is designed to be used **together with** the top-level `64`-case conformance corpus (`corpus/ktx2/`, `verify.py`, `267/267` coverage buckets) and the `40`-case negative suite (`corpus/invalid/`). Container variants (`supercompressionScheme = 1`, 60-byte 2-sample DFD, `kvdByteLength == 0`, KTX2 crop precedence) and extreme edge paths (range-coder model halving `>= 32768` / `>= 8192`, all 64/64 CEM pairs, `--strict` IDCT order/FMA sensitivity, DCT magnitude `256`, `RUN = 64` & `> 64`, DCT AC runs `32..62`, all stripe counts `1..16` with `R = 4` seams, a `> 1 MiB` decompressed Zstd side section, and non-BT.709 `colorPrimaries = 4` DFD) are covered in `corpus/ktx2/` cases `34`–`64`. For optional 10,000-file sharded stress validation, see [`../extended_stress/README.md`](../extended_stress/README.md). Because `verify_stress.py` checks exact SHA-256 digests, this suite targets **Tier 2 (`--strict`) bit-exact decoders**.

Every image in this corpus has been **8-way bit-exact SHA-256 verified** with zero mismatches and zero errors across:
- Official C++ `basisu_transcoder`
- Official Rust `xuastc-dec`
- Official C# `BasisUniversal.XuastcDec`
- Five independent clean-room decoders (three Rust, one C++17, one Python 3.14 + NumPy)

## Contents

| File | Description |
|---|---|
| `synthetic_stress.zip` | Deterministic ZIP archive (`ZIP_DEFLATED`, 6.75 MiB) containing all 2,464 `.ktx2` files (`s0001_*.ktx2` .. `s2464_*.ktx2`) |
| `hashes.tsv` | UTF-8 tab-separated golden SHA-256 manifest (1 header + 8,469 sorted `(file, level, layer, face)` image rows) |
| `manifest.json` | Machine-readable corpus statistics, archive/manifest SHA-256 digests, and full empirical coverage matrices |
| `verify_stress.py` | Zero-dependency Python 3 stdlib verifier (supports pre-decoded directories, candidate CLI runner, and batch TSV verification) |

## Coverage Highlights

- **All 14 ASTC 2D block sizes** (`4x4` through `12x12`): **176 files per block size** (`2,464` total).
- **All 6 XUASTC syntaxes (`s0..s5`) in every single block size:**
  - `s0` (4,732 images), `s1` (546), `s2` (574), `s3` (1,157), `s4` (728), `s5` (732).
- **Non-arithmetic mip levels (`L1+ > 64` blocks):** `368` L1+ images stay in `{s1, s2, s4, s5}` (`s1=84, s2=84, s4=112, s5=88`), while smaller mips (`<= 64` blocks down to `1x1`) exercise the small-mip arithmetic fallback.
- **Model priming & multi-stripe containers (up to 8 stripes):**
  - `s3`: 709 compact primed (`S=1`), 280 multi-stripe primed (`S>=2`), 168 multi-stripe unprimed (`S>=2`).
  - `s4`: 126 compact primed (`S=1`), 294 multi-stripe primed (`S>=2`), 308 multi-stripe unprimed (`S>=2`).
  - `s5`: 732 multi-stripe Zstd images (`S>=2`).
- **Weight-grid DCT full sweep:** DCT OFF (`1,262` images) and DCT ON across `Q = 0.5, 1, 5, 10, 12.5, 20, 25, 30, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 100`.
- **Container & colorspace variety:** 2,184 2D textures, 112 2-layer arrays, 56 3-layer arrays, 112 6-face cubemaps, 630 mipmapped files, 1,182 odd non-block-multiple dimension files, sRGB (5,336 images) & Linear (3,133 images), RGB (5,396 images) & RGBA (3,073 images), and `DeblockFilterID == 1` (1,082 files / 3,668 images; 91/176 per large block size `6x6`–`12x12`) vs `0` (1,382 files / 4,801 images).
- **ASTC block-level diversity (511,215 blocks):** 50,409 void-extent (`SOLID`), 1/2/3 partitions (292,144 / 151,466 / 17,196), all 4 dual-plane CCS channels (R=47,030, G=45,859, B=15,189, A=18,327), and all 8 LDR CEMs (`0, 4, 6, 8, 9, 10, 12, 13`).

## `hashes.tsv` Schema

Each row corresponds to one `(case_id, level, layer, face)` image, sorted lexicographically by `case_id` then `(level, layer, face)`:

```text
case_id  ktx2_bytes  ktx2_sha256  level  layer  face  width  height  bw  bh  syntax  stripes  primed  srgb  alpha  dct  deblock_id  astc_sha256  rgba_sha256  deblock_sha256
```

- `astc_sha256`: SHA-256 of the complete `.astc` file bytes (`16-byte ASTC header` using KTX2 level dimensions `width x height x 1` + `blocks_x * blocks_y * 16` physical ASTC block bytes).
- `rgba_sha256`: SHA-256 of tightly-packed raw `RGBA8` pixels (`width * height * 4` bytes) with CPU deblocking **OFF**.
- `deblock_sha256`: SHA-256 of tightly-packed raw `RGBA8` pixels (`width * height * 4` bytes) with 5-tap CPU deblocking **ON** whenever `deblock_id == 1`, or `-` when `deblock_id == 0`.

## Quick Start

### 1. Verify Archive Integrity

```bash
python3 corpus/synthetic_stress/verify_stress.py --verify-archive
```

### 2. Extract `.ktx2` Files

```bash
# Extract all 2,464 files (or add --block-size 6x6 --syntax 4 --limit 50)
python3 corpus/synthetic_stress/verify_stress.py --extract /tmp/xuastc_stress_ktx2
```

Or extract directly with Python stdlib / `unzip`:

```bash
unzip -q corpus/synthetic_stress/synthetic_stress.zip -d /tmp/xuastc_stress_ktx2
```

### 3. Verify a Candidate Decoder

**Option A — Pre-decoded output directory** (same layout as top-level `verify.py`: `<out_dir>/<case_id>/L<l>_Y<y>_F<f>.astc`, `_rgba.png` or `_rgba.rgba`, and `_deblock.png` or `_deblock.rgba` when `deblock_id == 1`):

```bash
python3 corpus/synthetic_stress/verify_stress.py /path/to/candidate_out --summary --strict
```

**Option B — Run a candidate CLI automatically** (extracts matching cases to a temporary directory and runs in parallel):

```bash
python3 corpus/synthetic_stress/verify_stress.py \
  --cmd "./my_decoder {input} {out_dir}" --jobs 8 --limit 100 --summary --strict
```

**Option C — Batch SHA-256 TSV verification** (fastest way to verify all 2,464 files / 8,469 images in milliseconds):

```bash
python3 corpus/synthetic_stress/verify_stress.py --tsv /path/to/candidate_hashes.tsv --summary --strict
```

Accepted TSV columns (header optional):
- 7 columns: `case_id  level  layer  face  astc_sha256  rgba_sha256  deblock_sha256`
- 12 columns: `case_id  level  layer  face  width  height  bw  bh  deblock_id  astc_sha256  rgba_sha256  deblock_sha256`
- 20 columns: identical schema to `hashes.tsv`

### Useful Filters & Options

- `--block-size 6x6` — test a single ASTC block size (`4x4` .. `12x12`)
- `--syntax 4` — test cases containing a specific XUASTC syntax (`0` .. `5`)
- `--case mip_` — substring filter on `case_id`
- `--limit 50` — test only the first `N` matching cases
- `--timeout 60` — per-case CLI timeout in seconds for `--cmd` (`0` to disable, default `60.0`)
- `--keep-temp` / `--temp-dir <dir>` — preserve extracted inputs and decoder outputs in `--cmd` mode
- `--summary` — print concise pass/fail totals only
- `--strict` — fail on unexpected `_deblock.png` / `_deblock.rgba` when `deblock_id == 0` or unexpected extra `L*_Y*_F*` image files (use `--verify-archive` to verify `synthetic_stress.zip` and `manifest.json`)

### Case-Name Tag Legend

Each filename has the form `s<0001..2464>_<bw>x<bh>_<tag>_<s0..s5>.ktx2`:

| Tag Prefix | Meaning |
|---|---|
| `s0`..`s5` / `s3p` / `s4pm` / `s5m2` | Profile/syntax focus (`p` = primed, `u` = unprimed, `m`/`m2` = multi-stripe / mipmapped) |
| `dq<Q>` | Weight-grid DCT quality sweep (`Q = 0.5 .. 100`, e.g., `dq12p5`, `dq100`) |
| `nodct` | DCT disabled (pure integer DPCM / raw weights) |
| `deb` / `nodeb` | `DeblockFilterID = 1` vs. `0` |
| `e_tall` / `e_wide` / `odd` | Edge aspect ratios and non-block-multiple odd dimensions |
| `mip` / `mip_lg` | Mipmap chains (including `L1+ > 64` blocks staying in `s1`/`s2`/`s4`/`s5`) |
| `arr2` / `arr3` / `cube` | 2-layer / 3-layer 2D texture arrays and 6-face cubemaps |
| `rgba` / `lin` / `solid` | Alpha channel, linear transfer function, and void-extent solid blocks |
| `hs<N>` / `um<N>` | High-stripe-count multi-stripe (`hs`) and unprimed multi-stripe (`um`) cases |
| `lrdo<N>` | Lossy RDO (`LRDO`) supercompressed cases at quality/lambda `N` |
