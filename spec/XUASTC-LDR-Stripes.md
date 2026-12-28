# XUASTC LDR - Stripes and Model Priming
Copyright (C) 2025-2026 Binomial LLC. All rights reserved except as granted under the [Apache 2.0 LICENSE](https://github.com/BinomialLLC/basis_universal/blob/master/LICENSE). Also see our [NOTICE file](https://github.com/BinomialLLC/basis_universal/blob/master/NOTICE). If you modify the Basis Universal source code, specifications, or wiki documents and redistribute the files, you must cause any modified files to carry prominent notices stating that you changed the files (see Apache 2.0 §4(b)).

# Table of Contents
- [Introduction](#introduction)
- [Level Syntax Byte](#level-syntax-byte)
- [Common Container Header](#common-container-header)
- [Syntax 3: Striped Arithmetic Container](#syntax-3-striped-arithmetic-container)
- [Syntax 4: Striped Hybrid Container](#syntax-4-striped-hybrid-container)
- [Syntax 5: Striped Full Zstd Container](#syntax-5-striped-full-zstd-container)
- [The Stripe Edge Rule](#the-stripe-edge-rule)
- [The Seam Rule](#the-seam-rule)
- [Model Priming (Flags Bit 0)](#model-priming-flags-bit-0)
- [Validation](#validation)
- [Decoding a Striped Level](#decoding-a-striped-level)
- [KTX2 m_profile Values](#ktx2-m_profile-values)
- [Reference Implementation Notes (Informative)](#reference-implementation-notes-informative)
  - [What the Reference Encoder Writes](#what-the-reference-encoder-writes)
  - [Compatibility](#compatibility)

# Introduction

A **striped** XUASTC LDR mipmap level splits its block rows into 1 to 16 horizontal **stripes**. Each stripe is coded independently: its first block row is coded as if it were the top row of the image, and its arithmetic models start fresh. So the stripes of a level can be decoded in parallel, one task per stripe, and a decoder produces exactly the same logical ASTC blocks whether it decodes the stripes serially or in parallel. See [XUASTC LDR Threaded Transcoding](XUASTC-LDR-Threaded-Transcoding) for how the reference transcoder uses this.

All three profiles can be striped: **full arithmetic** (syntax 3), **hybrid** (syntax 4) and **full Zstd** (syntax 5).

The arithmetic and hybrid containers also carry **model priming**: with flags bit 0 set, every stripe's arithmetic models start from a fixed built-in prior instead of flat counts. Priming improves compression on small levels and striped levels (where models would otherwise restart from flat counts), so levels that aren't split can still be stored as a 1-stripe ("compact") primed container.

This page extends the [XUASTC LDR Specification](XUASTC-LDR-Specification) and the [Arithmetic Profile](XUASTC-LDR-Arithmetic-Profile). Everything inside a stripe (the arithmetic level header, block decoding, the hybrid side streams' contents, the full Zstd profile's raw bits and streams) is decoded exactly as in those pages, except for the [stripe edge rule](#the-stripe-edge-rule) and [priming](#model-priming-flags-bit-0). The full Zstd profile has no arithmetic models: it's never primed.

All multi-byte integers on this page are **little endian, unaligned, fixed width**: `u16` = 2 bytes, `u32` = 4 bytes.

# Level Syntax Byte

The first byte of every XUASTC LDR mipmap level (one KTX2 image) selects its layout:

| Byte 0 | Layout | Defined in |
|---|---|---|
| 0 | Legacy full arithmetic blob (`cFullArith`) | [Arithmetic Profile](XUASTC-LDR-Arithmetic-Profile#profile-header---full-arithmetic) |
| 1 | Legacy hybrid blob (`cHybridArithZStd`) | [Arithmetic Profile](XUASTC-LDR-Arithmetic-Profile#profile-header---hybrid) |
| 2 | Legacy full Zstd blob (`cFullZStd`) | [Specification](XUASTC-LDR-Specification#xuastc-ldr-byte-stream---full-zstd-profile) |
| 3 | Striped arithmetic container (`XUASTC_LDR_STRIPED_ARITH_SYNTAX`) | [below](#syntax-3-striped-arithmetic-container) |
| 4 | Striped hybrid container (`XUASTC_LDR_STRIPED_HYBRID_SYNTAX`) | [below](#syntax-4-striped-hybrid-container) |
| 5 | Striped full Zstd container (`XUASTC_LDR_STRIPED_ZSTD_SYNTAX`) | [below](#syntax-5-striped-full-zstd-container) |
| 6-255 | Invalid | Decoders must reject it |

A legacy blob (0/1/2) always has flat (unprimed) models and is never striped. A container (3/4/5) is always a whole level: a container can't appear inside a stripe, and a stripe can't be decoded as a legacy blob row range.

### Quick-Reference: Syntaxes 0–5 Side by Side (Informative Summary)

| Syntax | Header Size | Primary Section (per stripe) | Trailing Level Bytes | Side Streams (raw `sign` idx) | Zstd Budget `B` | Consumption Policy | Priming (`flags & 1`) |
|---:|---|---|---|---|---:|---|---|
| **0** | 1 B (`00`) | Bare arith (`>= 5` B; level `>= 6` B) | N/A (whole level) | `0` (—) | — | `0xAF` sync & `run == 0` (arith EOF zero-pads) | No |
| **1** | 45 B (`01` + 10 lens + `m_unused`) | Bare arith (`>= 5` B) | Ignored after last section | `9`: 8 Zstd + raw `sign` (idx `4`) | `576` | No side-stream over-read; `0xAF` sync & `run == 0` | No |
| **2** | 85 B (`02` + 20 lens + `m_unused`) | `raw_bits` (`>= 1` B; `>= 7` B valid, `>= 8` B w/ DCT) | Ignored after last section | `19`: 18 Zstd + raw `sign` (idx `14`) | `1024` | Exact `mode_bytes` + no over-read on others; `0xAF` sync & `run == 0` | No |
| **3** | 4 B (`03 54 S flags`) + `6S` table (`S >= 2`) | Full arith blob: **`0x00` prefix** + arith (`byte_len >= 6` B) | **Forbidden** (exact sum on `S >= 2`; `S = 1` uses rest) | `0` (—) | — | Exact container sum (`S >= 2`); per-stripe `0xAF` sync & `run == 0` | Optional (`S = 1` requires `1`) |
| **4** | 4 B (`04 54 S flags`) + 36 B + tables (`S >= 2`) | Bare arith (**no `0x00` prefix**, `byte_len >= 5` B) | **Forbidden** (exact sum on `S >= 2`; `S = 1` uses rest) | `9`: 8 Zstd + raw `sign` (idx `4`) | `576` | **Exact** all 9 side sub-spans per stripe; `0xAF` sync & `run == 0` | Optional (`S = 1` requires `1`) |
| **5** | 3 B (`05 54 S`, **no `flags`**) + 76 B + `6S` + LEB128 (`S >= 2`) | `raw_bits` (`byte_len >= 7` B, `>= 8` B w/ DCT) | **Forbidden** (exact sum) | `19`: 18 Zstd + raw `sign` (idx `14`) | `1024` | **Exact** `raw_bits` & all 19 side sub-spans per stripe; `0xAF` sync & `run == 0` | No (`S = 2..16`) |

# Common Container Header

Syntax 3 and 4 start with the same 4 bytes (`xuastc_ldr_stripes_header`). Syntax 5 has a 3-byte header without the `flags` byte (see [below](#syntax-5-striped-full-zstd-container)); otherwise the fields are the same.

| Offset | Size | Field | Rule |
|---|---|---|---|
| 0 | 1 | `syntax` | 3 or 4 |
| 1 | 1 | `magic` | Must be `0x54` (`XUASTC_LDR_STRIPES_MAGIC`). Any other value is invalid and must be rejected. |
| 2 | 1 | `num_stripes` (S) | 1..16 if flags bit 0 is set, else 2..16 |
| 3 | 1 | `flags` | Bit 0 = primed models (`XUASTC_LDR_STRIPES_FLAG_PRIMED_MODELS`). Bits 1-7 are reserved and must be 0. |

**Compact form:** S = 1 with flags bit 0 set. It has no stripe table and no offset table; its single stripe codes every block row. An unprimed 1-stripe container is invalid (an unprimed level that isn't split is a legacy blob). A container with S >= 2 always has the tables, primed or not.

Each stripe descriptor in the stripe table (`xuastc_ldr_stripe_desc`, 6 bytes, all three syntaxes):

| Size | Field | Rule |
|---|---|---|
| 4 | `byte_len` (u32) | Size of the stripe's primary section, > 0 |
| 2 | `num_block_rows` (u16) | > 0 |

Stripe i codes block rows `[first_row(i), first_row(i) + num_block_rows(i))`, where `first_row(0) = 0` and `first_row(i) = first_row(i-1) + num_block_rows(i-1)`. The primary sections follow the tables in stripe (row) order, with no padding.

# Syntax 3: Striped Arithmetic Container

**Table form (S >= 2):**

| Offset | Size | Field |
|---|---|---|
| 0 | 4 | Header: `03 54 S flags` |
| 4 | 6 × S | Stripe table (S stripe descriptors; `byte_len >= 6` for each Syntax 3 stripe blob) |
| 4 + 6S | Σ `byte_len` | The S stripe blobs, in row order |

**Compact form (S = 1, primed):**

| Offset | Size | Field |
|---|---|---|
| 0 | 4 | Header: `03 54 01 01` |
| 4 | rest of the level | The single stripe blob (`>= 6` bytes) |

Each **stripe blob** is a complete legacy full arithmetic blob: the syntax byte `0x00`, then an arithmetic section of at least 5 bytes holding the full [System Header](XUASTC-LDR-Arithmetic-Profile#system-header-both-profiles) (with the **full image's** dimensions), the stripe's blocks, and the final sync marker. Any other first byte is invalid (so containers can't nest, and every stripe of a level uses the same syntax).

The compact form has no length field: like a legacy blob, a truncated compact level is detected by the arithmetic stream's final sync marker (and the KTX2 level size). The table form must account for every byte (see [Validation](#validation)).

# Syntax 4: Striped Hybrid Container

The hybrid profile's 9 side streams are **shared** by all stripes: each non-empty Zstd side stream is ONE Zstd frame for the whole level, holding every stripe's data in stripe order, and a per-stripe offset table says where each stripe's data starts in each decompressed stream. Each stripe has its own arithmetic section.

**Table form (S >= 2):**

| Offset | Size | Field |
|---|---|---|
| 0 | 4 | Header: `04 54 S flags` |
| 4 | 9 × 4 | `side_len[k]` (u32), k = 0..8: the stored byte size of side section k; 0 = empty |
| 40 | 6 × S | Stripe table: `byte_len` = the stripe's arithmetic section size (>= 5) |
| 40 + 6S | 36 × (S − 1) | `start[i][k]` (u32) for i = 1..S−1, k = 0..8, stripe-major (all 9 offsets of stripe 1, then stripe 2, ...): the byte offset of stripe i's data in the **decompressed** side stream k |
| 4 + 42S | Σ `byte_len` | The S arithmetic sections, in row order |
| ... | Σ `side_len` | The 9 side sections, in order k = 0..8 |

The tables take 4 + 42·S bytes (172 bytes for 4 stripes).

**Compact form (S = 1, primed):**

| Offset | Size | Field |
|---|---|---|
| 0 | 4 | Header: `04 54 01 01` |
| 4 | 9 × 4 | `side_len[k]` |
| 40 | rest − Σ `side_len` | The single arithmetic section (>= 5 bytes), coding every block row |
| ... | Σ `side_len` | The 9 side sections |

The compact form is 40 bytes of header vs. the legacy hybrid blob's 45.

An **arithmetic section** here is bare: no syntax byte (the container's syntax byte applies to every stripe). It is exactly what a legacy hybrid blob's arithmetic section holds: the full [System Header](XUASTC-LDR-Arithmetic-Profile#system-header-both-profiles) (full image dimensions), the stripe's arithmetic-coded symbols, and the final sync marker.

**Side sections**, in the legacy hybrid blob's order (see [Profile Header - Hybrid](XUASTC-LDR-Arithmetic-Profile#profile-header---hybrid) for their contents):

| k | Stream | Stored as |
|---|---|---|
| 0 | `mean0` (4-bit DC codes) | Zstd |
| 1 | `mean1` (byte DC codes) | Zstd |
| 2 | `run` (bytes) | Zstd |
| 3 | `coeff` (bytes) | Zstd |
| 4 | `sign` (1-bit codes) | Raw (uncompressed) |
| 5 | `weight2` (2-bit codes) | Zstd |
| 6 | `weight3` (4-bit codes holding 3-bit values) | Zstd |
| 7 | `weight4` (4-bit codes) | Zstd |
| 8 | `weight8` (bytes) | Zstd |

- Encoders must write each Zstd section with `side_len[k] > 0` as exactly one Zstd frame whose header stores the content size. `side_len[k] = 0` means the stream is empty for every stripe (no frame).
- Decoders query a Zstd section's declared decompressed size from frame 0 via their Zstd library's standard public API (e.g. `ZSTD_getFrameContentSize()` — see [Zstd Side Section Content Sizes and Size Bound](XUASTC-LDR-Specification#zstd-side-section-content-sizes-and-size-bound); invalid/unreadable frame, external dictionary requirement, missing content size, or content size above `INT32_MAX`: invalid), verify any trailing 4-byte XXH64 content checksum (`Content_Checksum_Flag == 1`), and decompress the whole section (e.g. bounded one-shot `ZSTD_decompressDCtx()` / `ZSTD_decompress()`), rejecting it unless decompression consumes the whole section and produces exactly that many bytes (including rejecting a declared content size of 0 that still emits data). Decoders **may reject** any skippable or trailing frame outright. (See [Reference Implementation Notes](#reference-implementation-notes-informative) and [XUASTC LDR Specification - Reference Implementation Notes](XUASTC-LDR-Specification#reference-implementation-notes-informative) for non-normative C++, Rust, and C# skippable/trailing-empty Zstd-frame tolerances.)
- The decompressed size `D[k]` of stream k is frame 0's declared `Frame_Content_Size` (queried via your Zstd library's standard public API; for the raw `sign` section, `side_len[4]`; 0 for an empty section).
- Stripe i reads the sub-span `[start[i][k], start[i+1][k])` of decompressed stream k, where `start[0][k] = 0` and `start[S][k] = D[k]` are implicit. Offsets must be non-decreasing in i and <= `D[k]`. Equal consecutive offsets (an empty sub-span) are valid.
- Every stripe starts every side stream on a byte boundary (the encoder flushes each bit-packed stream at the end of every stripe), so all offsets are byte offsets. Within a sub-span, codes are packed LSB first and never cross bytes, exactly as in the legacy hybrid blob. The unused high bits of a bit-packed sub-span's last byte are padding: encoders MUST write them as 0, and they carry no meaning.
- **Exact consumption:** each stripe must read exactly its whole sub-span of every side stream. Reading past the end of a sub-span (over-read) is invalid, and so is leaving bytes unread (under-read). A byte counts as read once any code in it has been read, so a sub-span is consumed exactly when its last byte holds at least one code the stripe reads. In closed form, for a bit-packed side stream with `val_bits ∈ {1, 2, 4, 8}` (`vals_per_byte = 8 / val_bits`) and `codes_read >= 0` codes read by the stripe, exact consumption holds iff `((codes_read + vals_per_byte - 1) / vals_per_byte) == subspan_byte_len` (integer division, giving `0` when `codes_read == 0`, with no over-read). A stripe never sees another stripe's bytes. An empty sub-span that the stripe never reads is valid.

# Syntax 5: Striped Full Zstd Container

The full Zstd profile's 19 side streams (every section of a [legacy full Zstd blob](XUASTC-LDR-Specification#xuastc-ldr-byte-stream---full-zstd-profile) except `raw_bits`) are **shared** by all stripes, as in syntax 4: each non-empty Zstd stream is ONE Zstd frame for the whole level, holding every stripe's data in stripe order. Each stripe has its own `raw_bits` section (its primary section).

The profile has no arithmetic models, so syntax 5 has **no flags byte** and no priming, and **no compact form**: a full Zstd level that isn't split is a legacy full Zstd blob (byte 0 = 2), so S is always 2..16. (A future variant would need a new syntax byte value.)

| Offset | Size | Field |
|---|---|---|
| 0 | 3 | Header: `05 54 S` (syntax 5, magic `0x54`, S = 2..16) |
| 3 | 19 × 4 | `side_len[k]` (u32), k = 0..18: the stored byte size of side section k; 0 = empty |
| 79 | 6 × S | Stripe table: `byte_len` = the stripe's `raw_bits` section size (>= 7) |
| 79 + 6S | V | Offset table: varint byte counts (below), V bytes in total |
| 79 + 6S + V | Σ `byte_len` | The S `raw_bits` sections, in row order |
| ... | Σ `side_len` | The 19 side sections, in order k = 0..18 |

The tables take 79 + 6·S + V bytes.

**Side sections**, in the legacy full Zstd blob's section order after `raw_bits` (see [Zstd Profile Details](XUASTC-LDR-Specification#zstd-profile-details) for their contents):

| k | Stream | Stored as |
|---|---|---|
| 0 | `mode_bytes` | Zstd |
| 1 | `solid_dpcm` | Zstd |
| 2 | `endpoint_dpcm_reuse_indices` | Zstd |
| 3 | `use_bc_bits` | Zstd |
| 4-9 | `endpoint_dpcm_3bit` .. `endpoint_dpcm_8bit` | Zstd |
| 10 | `mean0_bits` | Zstd |
| 11 | `mean1_bytes` | Zstd |
| 12 | `run_bytes` | Zstd |
| 13 | `coeff_bytes` | Zstd |
| 14 | `sign_bits` | Raw (uncompressed) |
| 15 | `weight2_bits` | Zstd |
| 16 | `weight3_bits` | Zstd |
| 17 | `weight4_bits` | Zstd |
| 18 | `weight8_bytes` | Zstd |

**`raw_bits` sections:** stripe i's section is exactly what a legacy full Zstd blob's `raw_bits` section would hold for the stripe's rows: the full [System Header](XUASTC-LDR-Specification#system-header) (with the **full image's** dimensions), the raw bits of the stripe's blocks, and the final sync marker, flushed to a whole byte.

**Offset table:** for stripes i = 0..S−2 (stripe-major: all of stripe 0's entries, then stripe 1's, ...), and for each side stream k with `side_len[k] > 0`, in order of k: `cnt[i][k]`, stripe i's byte count in the **decompressed** stream k, as an unsigned LEB128 varint. A stream with `side_len[k] = 0` has no entries (every stripe's count is 0), and the last stripe has none (it gets the rest of every stream). The table has no length field: it ends after its last varint.

- **Varint:** 7 bits per byte, low group first; bit 7 set means another byte follows (e.g., `176 = 48 + 128` encodes as `B0 01`). At most 5 bytes; value <= `UINT32_MAX`.
- **Minimal (canonical) encoding only:** the last byte is non-zero unless the varint is the single byte `00`, so a 5-byte varint's last byte is in [1, 15]. Decoders must reject non-minimal encodings (e.g. `80 00`), varints longer than 5 bytes, and values above `UINT32_MAX`. The encoder always writes the minimal form.
- `D[k]`, the decompressed size of stream k, is frame 0's declared `Frame_Content_Size` (queried via your Zstd library's standard public API; for the raw `sign` section, `side_len[14]`; 0 for an empty section). `start[0][k] = 0` and `start[i+1][k] = start[i][k] + cnt[i][k]`; stripe i reads `[start[i][k], start[i+1][k])`, and the last stripe reads `[start[S−1][k], D[k])`. Every `start[i][k]` (a 64-bit running sum) must be <= `D[k]`, so the last stripe's remainder is >= 0. Empty sub-spans are valid.

Rules shared with syntax 4: a Zstd section with `side_len[k] > 0` must be exactly one Zstd frame whose header stores the content size (encoders); decoders query frame 0's declared `Frame_Content_Size` via their Zstd library's standard public API and require the whole section to decompress to exactly that size (also when it's 0), [as for syntax 4](#syntax-4-striped-hybrid-container); every stripe starts every side stream on a byte boundary (the encoder flushes each bit-packed stream at the end of every stripe), and codes within a sub-span are packed exactly as in the legacy blob.

**Exact consumption:** each stripe must consume its `raw_bits` section exactly (every byte fetched, no unread bytes: the final sync marker ends in its last byte, and only the padding bits after the marker in that byte, which encoders MUST write as 0, are unread — in closed form, with `bits_read_incl_sync` total bits read including the System Header, block raw bits, and 8-bit sync marker, `bits_read_incl_sync <= stripe_raw_bits_byte_len * 8` and `((bits_read_incl_sync + 7) / 8) == stripe_raw_bits_byte_len`) and exactly its sub-span of every side stream (`((codes_read + vals_per_byte - 1) / vals_per_byte) == subspan_byte_len`, where `vals_per_byte = 8 / val_bits`; over-reads and under-reads are invalid; an empty sub-span the stripe never reads is valid). Unlike a legacy full Zstd blob (see [Section and Bit Reading Rules](XUASTC-LDR-Specification#section-and-bit-reading-rules)), the level must account for every byte.

**Validation** (all of these can be checked before any Zstd decompression, allocation or block output):

1. At least 3 bytes; syntax 5; magic `0x54`; S in 2..16.
2. The fixed tables are present: level size >= 79 + 6S, computed before reading any table entry.
3. Every `byte_len > 0` and `num_block_rows > 0`.
4. The offset table parses (minimal varints as above), byte by byte, never past the end of the level.
5. Σ `byte_len` + Σ `side_len` == level size − (79 + 6S + V) **exactly** (64-bit sums).
6. Every stripe's `raw_bits` section is >= 7 bytes (8 with DCT: the System Header is 44 bits, 52 with DCT, plus the 8-bit final sync marker), its System Header decodes with non-zero width and height, and every stripe's header equals stripe 0's in block size, sRGB flag, width, height, alpha flag, DCT flag and DCT Q.
7. Σ `num_block_rows` == the level's block row count, and the [seam rule](#the-seam-rule) for stripes 0..S−2.
8. Every non-empty Zstd section declares a known `Frame_Content_Size` <= `INT32_MAX` (queried via your Zstd library's standard public API), and no single content size, nor the sum of the 18, exceeds `num_blocks × 1024` bytes (`num_blocks` from the level header; the same bound as legacy full Zstd blobs, see [Zstd Side Section Content Sizes and Size Bound](XUASTC-LDR-Specification#zstd-side-section-content-sizes-and-size-bound)).
9. Every `D[k]`, including the raw `sign` section's `side_len[14]`, is <= `INT32_MAX`, and every `start[i][k]` <= `D[k]`.

While decoding, a syntax 5 level is also invalid if a non-empty Zstd section doesn't decompress to exactly its first frame's content size (consuming the whole section; a section that declares 0 but contains data is invalid), a stripe doesn't consume its `raw_bits` section or a side stream sub-span exactly, or any stripe breaks the [stripe edge rule](#the-stripe-edge-rule), fails its final sync marker check, or fails any legacy block decoding check.

# The Stripe Edge Rule

Within a stripe, block decoding is exactly the legacy decoding, run over the stripe's rows only, with the stripe's first block row `first_row` taking the role of block row 0. Everything that refers to a block row above `first_row` is unavailable, exactly as it is above the image's top edge. In the [arithmetic profile pseudocode](XUASTC-LDR-Arithmetic-Profile#high-level-block-decoding) and the [full Zstd profile's block decoding rules](XUASTC-LDR-Specification#block-decoding), read `by > 0` as `by > first_row`, `by == 0` as `by == first_row`, and a row bound `>= 0` (or `< 0`) as `>= first_row` (or `< first_row`). Concretely:

- The upper and diagonal neighbor states are null on the stripe's first row, which also selects the "no upper neighbor" contexts (config reuse, partition hash, endpoint blue contraction and weight DCT context bits). *(Reminder from [Arithmetic Profile](XUASTC-LDR-Arithmetic-Profile#high-level-block-decoding): for 4-context neighbor models combining left and upper neighbor bits, an absent neighbor supplies bit `1` — so block `(0, first_row)` uses context `3`, whereas the `SOLID` color predictor uses `0` when both neighbors are absent.)*
- A RUN command at `(bx = 0, by = first_row)` is invalid. Runs never cross block rows (as in the legacy profile).
- `REUSE_CFG_ENDPOINTS_UP`/`_DIAG`, and RAW configuration reuse from the upper or diagonal neighbor, on the stripe's first row are invalid.
- An endpoint reuse delta that points to a row `< first_row` is invalid.
- The SOLID color predictor has no upper fallback on the first row: at `(0, first_row)` the predictor is zero in every channel (like block (0,0)).
- All other decoder state is fresh for every stripe: the arithmetic decoder, every model (including lazily created submode models), the partition hashes, the run-length contexts, the block history ring buffers, and (hybrid) the side stream readers.
- **Syntax 5:** the full Zstd profile's [block decoding](XUASTC-LDR-Specification#block-decoding) follows the same rule (it has the same neighbor references: upper and diagonal block states, runs, config and endpoint reuse, the solid color predictor). Its trial mode and partition hashes, run state, `raw_bits` reader and side stream readers are fresh for every stripe.

"Invalid" means the level is non-conformant and the decoder must fail (see [Validation](#validation)).

# The Seam Rule

Every stripe except the last must have a non-zero multiple of R block rows, where `R = 4 / gcd(block_height, 4)`:

| Block height | R |
|---|---|
| 4, 8, 12 | 1 |
| 6, 10 | 2 |
| 5 | 4 |

So every stripe edge falls on a 4-texel boundary. (The last stripe may have any row count > 0.) Decoders must reject a container that breaks this rule, even though a serial decoder doesn't need it: it lets parallel back ends (e.g. 4x4 target block encoders) split work at stripe edges.

# Model Priming (Flags Bit 0)

Syntax 3 and 4 only (syntax 5 has no flags byte and is never primed). With flags bit 0 set, every stripe's arithmetic models, right after their normal initialization (as declared in [Constants and Arithmetic Decoding Models](XUASTC-LDR-Arithmetic-Profile#constants-and-arithmetic-decoding-models)), are **primed**: their initial counts are replaced by a fixed prior ("prior set 0"). Nothing else changes: the models keep their normal adaptation and update schedule, and no other data is affected. Without bit 0, the models start flat, as in a legacy blob.

Priming is **integer only**: encoder and decoder must build bit-identical primed models on every platform. The definition below is complete.

## Priming a Model

The model structures and operations are those of [XUASTC LDR Arithmetic/Range Coding](XUASTC-LDR-Range-Coding).

**Multi-symbol model** (`arith_data_model`, n symbols, primed with counts `c[0..n-1]`, each in [1, 1024]), applied to a model that was just initialized (`init_multi_model(model, n, faster_update)` — note that `saved_interval` and `saved_countdown` preserve the schedule established by that model's `faster_update` flag in [Constants and Arithmetic Decoding Models](XUASTC-LDR-Arithmetic-Profile#constants-and-arithmetic-decoding-models)):

```
function prime_multi_model(model, c[]):
  saved_interval = model.update_interval            // as set by reset_multi_model()
  saved_countdown = model.num_syms_until_next_update
  model.total_sym_freq = 0
  for i = 0 to model.num_data_syms - 1:
    model.sym_freqs[i] = c[i]
    model.total_sym_freq += c[i]
  update_multi_model(model)                          // rebuilds cum_sym_freqs from the primed counts
  model.update_interval = saved_interval             // keep reset's update schedule
  model.num_syms_until_next_update = saved_countdown
```

(The primed totals are always below `DM_MAX_COUNT`, so `update_multi_model()` never halves them here.)

**Binary model** (`arith_bit_model`, primed with `c0` zeros and `c1` ones):

```
function prime_bit_model(model, c0, c1):
  reset_binary_model(model)          // bit0_count = 1, bit_count = 2, update_interval = 4, bits_until_update = 4
  model.bit0_count = c0
  model.bit_count = c0 + c1
  model.bit0_prob = (c0 * (0x80000000 / model.bit_count)) >> (31 - BM_LEN_SHIFT)   // integer division
```

## The Prior Tables

**Self-Check Hash (`g_prior_weights[94]`, Standard FNV-1a 64-Bit, basis `0xCBF29CE484222325`, prime `0x100000001B3`):** Serializing all 94 entries as little-endian `uint16_t` (`188` bytes) produces **`0x0C1BFD9549D99B63`**. *(Optional plain-ASCII hex companion file in the conformance kit: `spec/tables/priming_prior_weights_u16le.hex.txt`, convertible via `xxd -r -p` → `.bin` → `xxd -i`.)*

```
g_prior_weights[94] =
{
  64, 927, 2, 2, 2, 3,                                          // [0] mode: SOLID, RAW, REUSE L/U/D, RUN
  60, 2, 2, 2, 60, 2, 60, 2, 60, 2, 2, 2, 60, 2,                 // [6] CEM: 14 symbols (the CEM value)
  4, 2, 1,                                                      // [20] subset count
  100, 40, 30, 10, 1,                                           // [23] CCS
  15, 15,                                                       // [28] grid size
  3, 2, 2,                                                      // [30] grid anisotropy
  4096, 3862, 3236, 2411, 1597, 940, 492, 229, 95, 35, 11, 3, 1,  // [33] DCT mean bell
  345, 74, 49, 44, 23, 32, 63, 116, 45, 19, 12, 10, 9, 12, 15, 19,
  16, 10, 8, 6, 6, 7, 8, 8, 8, 7, 5, 5, 5, 5, 5, 6,              // [46] endpoint reuse delta (g_reuse_xy_deltas order)
  45, 40, 57, 857, 342, 81, 55, 522, 101, 288, 48, 563, 582, 122, 24, 272  // [78] config reuse, 4 per context
}

g_prior_ctx_syms[16] =
{
  0, 4, 6, 8, 9, 10, 12, 13,      // [0] CEM
  0, 0xFF, 0xFF, 0xFF, 0xFF,      // [8] CCS (context 0 only)
  0, 1, 2                         // [13] subset count, grid size, grid anisotropy
}
```

## The Model Families

The data models are primed in this order (the order doesn't affect the result: each model is primed independently). A family's "model m" is the model array element with index m, i.e. the model selected by context m. `S` is the family's strength (its total pseudo-count). The alphabet size n of each model is the one it's initialized with.

| # | Family (models) | n | Shape | S | Parameters |
|---|---|---|---|---|---|
| 0 | `mode_model` (1) | 6 | Table | 32 | ofs 0, len 6 |
| 1 | `solid_color_dpcm_model[4]` | 256 | DPCM | 1024 | p0 = 2339, p1 = 0, p2 = 3 |
| 2 | `dpcm_endpoint_models[17]` | levels of endpoint range 4 + m | DPCM | 1024 | p0 = 1282, p1 = 198, p2 = 4 |
| 3 | `raw_weight_models[12]` (weight DPCM) | levels of weight range m | DPCM | 128 | p0 = 1854, p1 = 403, p2 = 0 |
| 4 | `cem_index_model[8]` | 14 | Table | 16 | ofs 6, len 14, stride 0; ctx ofs 0, p0 = 700 |
| 5 | `subset_index_model[3]` | 3 | Table | 16 | ofs 20, len 3, stride 0; ctx ofs 13, p0 = 4 |
| 6 | `ccs_index_model[5]` | 5 | Table | 16 | ofs 23, len 5, stride 0; ctx ofs 8, p0 = 500 |
| 7 | `grid_size_model[2]` | 2 | Table | 16 | ofs 28, len 2, stride 0; ctx ofs 13, p0 = 70 |
| 8 | `grid_aniso_model[3]` | 3 | Table | 16 | ofs 30, len 3, stride 0; ctx ofs 13, p0 = 4 |
| 9 | `dct_run_len_model` (1) | 65 | Run | 1024 | p0 = 1438 |
| 10 | `dct_coeff_mag` (1) | 255 | Mag | 1024 | - |
| 11 | `weight_mean_models[2]` | 9, 33 | Bell | 256 | ofs 33, len 13 |
| 12 | `endpoint_reuse_delta_model` (1) | 32 | Table | 256 | ofs 46, len 32 |
| 13 | `config_reuse_model[4]` | 4 | Table | 16 | ofs 78, len 4, stride 4 |

**Shapes.** Each shape gives integer weights `w[0..n-1]` (all arithmetic is unsigned integer, `/` truncates):

```
DPCM (residual r, with wrap-around: symbols near 0 and near n are small residuals):
  rho = p0 + p1 * floor(log2(n))
  g = 4096
  for d = 0 to n / 2:
    w[d] = g + p2
    if d > 0: w[n - d] = g + p2
    g = (g * rho) >> 12

Table:
  for i = 0 to n - 1:
    w[i] = (i < len) ? g_prior_weights[ofs + m * stride + i] : 1
  if the family has a ctx ofs:
    s = g_prior_ctx_syms[ctx ofs + m]
    if s < n: w[s] += p0          // (0xFF: no extra weight)

Run (DCT run lengths 0..63, then the EOB symbol 64):
  g = 4096, total = 0
  for i = 0 to n - 2:
    w[i] = g
    total += g
    g = (g * p0) >> 12
  w[n - 1] = (total * 2) / 5

Mag (DCT AC magnitude mag = symbol + 1):
  for i = 0 to n - 1:
    mag = i + 1
    w[i] = 16777216 / (mag * mag * (mag + 3) / 4 + 1)

Bell (DCT mean, symbol j):
  for j = 0 to n - 1:
    dist2 = |2 * j - (n - 1)|
    w[j] = g_prior_weights[ofs + min((dist2 * 25 + n) / (2 * n), len - 1)]
```

**Counts.** Every shape weight `w[i]` fits in an unsigned 32-bit integer. With `W = w[0] + ... + w[n-1]`: `c[i] = max(1, (w[i] * S + W / 2) / W)`, where `W` and the product `w[i] * S` (and so the whole numerator) are computed in unsigned 64-bit arithmetic: 32 bits would overflow (e.g. the Mag family's `w[0]` is 2^23 and its `S` is 1024). The model is then primed with `prime_multi_model(model, c)`. *(Worked example — `mode_model`: `g_prior_weights[0..6] = [64, 927, 2, 2, 2, 3]`, `W = 1000`, `S = 32` → `c = [2, 30, 1, 1, 1, 1]`, `total_sym_freq = 36`; never pass raw `g_prior_weights` directly into `prime_multi_model()`.)*

**Bit models.** Each bit model gets `c1 = clamp((p1_percent * 16 + 50) / 100, 1, 15)` and `c0 = 16 - c1`, then `prime_bit_model(model, c0, c1)`:

| Bit model | p1_percent |
|---|---|
| `is_base_ofs_model` | 3 |
| `use_dpcm_endpoints_model` | 98 |
| `use_dct_model[0..3]` | 16, 64, 56, 95 |
| `endpoints_use_bc_models[0..3]` | 23, 61, 60, 82 |
| `use_part_hash_model[0..3]` | 31, 31, 31, 31 |

**Not primed:** the submode models, `part2_hash_index_model` and `part3_hash_index_model`, the raw endpoint models (`raw_endpoint_models[]`), and the run-length gamma contexts. They start flat, as in a legacy blob.

**Hybrid (syntax 4):** the same prior. A hybrid stripe never reads **any** of the four weight/DCT arithmetic models (`raw_weight_models[]`, `weight_mean_models[]`, `dct_run_len_model`, and `dct_coeff_mag` — their data lives in the side streams), so skipping initialization or priming of any or all four has zero effect on decoding; every model a hybrid arithmetic section does read is primed identically to syntax 3. *(For the `0xAD08C07FA7083F41` conformance hash below, always build and prime the **full 14-family arithmetic model set**.)*

**Conformance check.** The reference code initializes one full arithmetic model set (every data model of the table above, with the solid color DPCM models using `faster_update`, and the 14 bit models), primes it, and hashes the complete state with 64-bit FNV-1a, each value hashed as 4 little endian bytes:

- **Hashed values, in this order:** for every data model in the table's order, `num_data_syms`, each `sym_freqs[i]`, `total_sym_freq`, each of the n + 1 `cum_sym_freqs[i]`, `update_interval` and `num_syms_until_next_update`; then for every bit model in the order of the bit model table above (`is_base_ofs_model`, `use_dpcm_endpoints_model`, `use_dct_model[0..3]`, `endpoints_use_bc_models[0..3]`, `use_part_hash_model[0..3]` — note that `use_dpcm_endpoints_model` precedes `use_dct_model[0..3]`, matching the bit-model table above rather than the Arithmetic Profile declaration order), `bit0_prob`, `bit0_count`, `bit_count`, `bits_until_update` and `update_interval`.
- **Hash parameters:** prime `0x100000001B3`, and a non-standard offset basis: the reference code uses `1469598103934665603` (`0x14650FB0739D0383`, which is the standard FNV-1a basis `14695981039346656037` / `0xCBF29CE484222325` with its last decimal digit dropped). Implementations must use this exact basis.
- **Result:** must be `0xAD08C07FA7083F41`. (With the standard basis the hash would be `0x16D4A29D229D0823`.) The data models hold 2933 counts in total; the largest primed total is 1255, far below `DM_MAX_COUNT`.

An implementation written from this section alone reproduces both hash values above.

A legacy blob (syntax byte 0, 1 or 2 as the level's first byte) is never primed. Priming is signalled only by a syntax 3 or 4 container's flags byte, and then applies to every stripe of that container: the full arithmetic stripe blobs of syntax 3 (each starts with `0x00`) and the bare hybrid arithmetic sections of syntax 4. Nothing else can be primed.

# Validation

Any input may be invalid. A decoder must check all of the following **before** it outputs any block, and treat any failure as an invalid level (return failure, never crash or assert).

Syntax 5 has its own list (in [its section](#syntax-5-striped-full-zstd-container)); for syntax 3 and 4:

1. At least 4 bytes; syntax 3 or 4; magic `0x54`; flags bits 1-7 clear; S in range for the flags.
2. The tables are present: level size >= table size (syntax 3: 4 + 6S, compact 4; syntax 4: 4 + 42S, compact 40), computed before reading any table entry.
3. Table form: every `byte_len > 0` and `num_block_rows > 0`.
4. Σ `byte_len` + Σ `side_len` == level size − table size **exactly** (64-bit sums: no trailing bytes). Compact form: the single primary section (level size − table size − Σ `side_len`) must be > 0 (and fit a `u32`).
5. Every stripe's primary section: syntax 3 starts with `0x00`; its arithmetic section is >= 5 bytes; its System Header decodes (header marker, valid block size index, dimensions, Q); and every stripe's header equals stripe 0's in block size, sRGB flag, width, height, alpha flag, DCT flag and DCT Q.
6. Σ `num_block_rows` == the level's block row count, `ceil(height / block_height)` (implicit in the compact form).
7. The [seam rule](#the-seam-rule) for stripes 0..S−2.
8. Syntax 4 only: every non-empty Zstd section declares a known `Frame_Content_Size` <= `INT32_MAX` (queried via your Zstd library's standard public API), and no single content size, nor the sum of the 8, exceeds `num_blocks × 576` bytes (`num_blocks` from the level header; the same bound as legacy hybrid blobs, see [Zstd Side Section Content Sizes and Size Bound](XUASTC-LDR-Specification#zstd-side-section-content-sizes-and-size-bound)); every `D[k]`, including the raw `sign` section's `side_len[4]`, is <= `INT32_MAX`; every `start[i][k]` is non-decreasing in i and <= `D[k]`.

While decoding, a level is also invalid if (syntax 4) a non-empty Zstd section doesn't decompress to exactly its first frame's content size (consuming the whole section; a section that declares 0 but contains data is invalid), a stripe over-reads or under-reads any side stream sub-span, or any stripe breaks the [stripe edge rule](#the-stripe-edge-rule), fails its final sync marker check, or fails any legacy block decoding check. One failing stripe makes the whole level invalid; output buffer contents are then unspecified.

# Decoding a Striped Level

1. Validate the container (above).
2. Report the level's dimensions etc. from stripe 0's System Header (all stripes agree).
3. Syntax 4 and 5: decompress each non-empty Zstd side section once into a whole-level buffer, and check its size. The sections are independent, so they may be decompressed in any order or in parallel.
4. Decode each stripe's rows from its primary section (and, syntax 4 and 5, its side stream sub-spans), with fresh models (syntax 3/4), primed if flags bit 0 is set. The stripes are independent: they may be decoded in any order or in parallel, and the resulting logical ASTC blocks are identical.

A row-range decoder that implements the [stripe edge rule](#the-stripe-edge-rule) with `first_row = 0` and all rows is exactly the legacy decoder, so one implementation serves legacy blobs, stripes and compact containers.

# KTX2 m_profile Values

How a level's bytes are found in a `.ktx2` file is summarized in [XUASTC LDR - Container and KTX2](XUASTC-LDR-Container-and-KTX2). The KTX2 seek table's per-image `m_profile` word ([KTX2 details](KTX2-File-Format-Support-Technical-Details)) stores the level's byte 0 in its low 8 bits and the codec variant (`1`) in bits 8–15:

| `m_profile` | Level |
|---|---|
| `0x100` | Legacy full arithmetic blob |
| `0x101` | Legacy hybrid blob |
| `0x102` | Legacy full Zstd blob |
| `0x103` | Striped arithmetic container (syntax 3), including the compact 1-stripe primed form |
| `0x104` | Striped hybrid container (syntax 4), including the compact 1-stripe primed form |
| `0x105` | Striped full Zstd container (syntax 5) |

Writers must write `m_profile` this way (high 16 bits 0). The low byte 3, 4, or 5 identifies a striped or primed container rather than a separate entropy profile: syntax 3 holds full arithmetic data, syntax 4 holds hybrid data, and syntax 5 holds full Zstd data. Decoders ignore `m_profile` and dispatch on the level's byte 0.

# Reference Implementation Notes (Informative)

- **C++ reference entry points:** model priming is implemented in `arith::xuastc_ldr_prime_models()` and `xuastc_ldr_init_prior_counts()` in [transcoder/basisu_transcoder.cpp](https://github.com/BinomialLLC/basis_universal/blob/master/transcoder/basisu_transcoder.cpp). Unaligned fixed-width header fields use `basisu::packed_uint<2>` / `packed_uint<4>`.
- **Obsolete development magic (`0x53`):** an unreleased pre-v3.0 development container used magic `0x53`; conforming decoders reject any magic byte other than `0x54`.
- **Priming self-check:** the reference C++ encoder and transcoder run the FNV-1a priming self-check once per process and fail closed on a mismatch (rejecting primed levels / refusing to write them).
- **Hybrid priming of unused DCT models:** in both the C++ transcoder (`xuastc_ldr_prime_stripe_models()`) and Rust `xuastc-dec`, `dct_run_len_model` and `dct_coeff_mag` are still initialized and primed in a hybrid stripe even though hybrid never reads them (only `raw_weight_models[]` and `weight_mean_models[]` stay uninitialized). This has no effect on the bitstream, but matters if comparing full-model hashes.
- **Zstd side sections (syntax 4 and 5):** see [XUASTC LDR Specification - Reference Implementation Notes](XUASTC-LDR-Specification#reference-implementation-notes-informative) for non-normative C++, Rust, and C# Zstd-frame compatibility tolerances (such as treating a skippable-only section as 0 output or tolerating trailing empty/skippable frames) and 32-bit/64-bit budget caps.

## What the Reference Encoder Writes

This subsection is informative: decoders must accept any container that passes [validation](#validation), whatever its stripe split.

- **Which levels:** every level of every profile. Small levels (64 or fewer blocks) of hybrid and full Zstd files are coded with the full arithmetic profile (as before). They're never split; those of full arithmetic and hybrid files are primed like the file's other levels (below), those of full Zstd files are never primed (they stay legacy full arithmetic blobs).
- **Priming** (default on, full arithmetic and hybrid files only; full Zstd files are never primed): every such level with >= 3 blocks is primed, so it's a container even when it isn't split (the compact form). Levels with 1-2 blocks stay legacy unprimed blobs (priming doesn't pay for the 4-byte header there).
- **Stripe count:** levels with <= 64 blocks are never split. Otherwise, by default `min(max_stripes, ceil(total_blocks / 2048), block_rows / 16)` with `max_stripes` = 8 by default, then clamped to 16 and to `ceil(block_rows / R)` (the seam rule); fewer than 2 means not split.
- **Row split:** as even as possible, every stripe but the last a multiple of R rows.
- **Hybrid side streams:** each stream's per-stripe data is concatenated in stripe order and Zstd compressed as one frame; each stripe's `start[i][k]` is the concatenated stream's size before stripe i's data is appended.
- **Full Zstd levels:** a level the rules split is a syntax 5 container, any other level a legacy full Zstd blob (never primed, no compact form). Each stream's per-stripe data is concatenated in stripe order and Zstd compressed as one frame, exactly like the legacy blob's streams; `sign` stays raw; `cnt[i][k]` is stripe i's byte count in stream k.

For command line options, Zstd compression settings, API flags, and stripe inspection queries, see the [ASTC and XUASTC LDR Usage Guide](https://github.com/BinomialLLC/basis_universal/wiki/ASTC-and-XUASTC-LDR-Usage-Guide).

## Compatibility

- **Released transcoders (v2.5 and earlier) reject striped and primed levels cleanly.** They don't know syntax bytes 3/4/5 and decode the level as full arithmetic data starting at byte 1. The magic `0x54` makes the first 5-bit header marker read 10 instead of 1, so the decode fails its header marker check before any block is output. (Any byte 1 outside `[0x07, 0x0F]` has this property.) A reader that only knows v2.5 can also detect containers from the KTX2 seek table: a low byte of `m_profile` > 2 means the level requires a v3.0+ transcoder.
- Because priming turns even unsplit levels into compact 1-stripe containers, **a default arithmetic or hybrid file needs a v3.0+ transcoder, even if no level is split.**
- **Full Zstd profile files are striped by default too**, with the same rules (they're never primed). Levels below the split threshold stay legacy blobs (syntax 2, or syntax 0 for <= 64 blocks) and remain v2.5-decodable; split levels (syntax 5) need a v3.0+ transcoder.
- **v2.5 backwards compatibility:** disabling both striping and model priming (or striping alone for full Zstd files) causes every level to be written as a legacy blob (syntax 0, 1, or 2), which v2.5 transcoders decode directly. See the [Usage Guide](https://github.com/BinomialLLC/basis_universal/wiki/ASTC-and-XUASTC-LDR-Usage-Guide) for the encoder options to write v2.5-compatible files.
- Single-threaded decoders gain nothing from stripes, and a striped level is slightly larger than an unsplit level.
