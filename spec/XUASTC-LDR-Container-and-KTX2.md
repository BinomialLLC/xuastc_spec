# XUASTC LDR - Container and KTX2
Copyright (C) 2025-2026 Binomial LLC. All rights reserved except as granted under the [Apache 2.0 LICENSE](https://github.com/BinomialLLC/basis_universal/blob/master/LICENSE). Also see our [NOTICE file](https://github.com/BinomialLLC/basis_universal/blob/master/NOTICE). If you modify the Basis Universal source code, specifications, or wiki documents and redistribute the files, you must cause any modified files to carry prominent notices stating that you changed the files (see Apache 2.0 §4(b)).

# Table of Contents
- [Introduction](#introduction)
- [KTX2 Header and Level Index](#ktx2-header-and-level-index)
  - [Normative Container and Validation Limits](#normative-container-and-validation-limits)
- [The Seek Table (Supercompression Global Data)](#the-seek-table-supercompression-global-data)
- [Data Format Descriptor](#data-format-descriptor)
- [Level Dimensions](#level-dimensions)
- [Key/Value Data](#keyvalue-data)
- [Mipmaps, Arrays and Cubemaps](#mipmaps-arrays-and-cubemaps)
- [Reference Implementation Notes (Informative)](#reference-implementation-notes-informative)

# Introduction

The [XUASTC LDR specification](XUASTC-LDR-Specification) and its sub-pages define one **level bitstream**: the bytes of one image (one mipmap level of one array layer and one cubemap face), starting with the [syntax byte](XUASTC-LDR-Stripes#level-syntax-byte). **Scope note:** this document is oriented specifically toward XUASTC LDR — it is **not** a full KTX 2.0 specification, but a minimal, self-contained container specification covering only what is needed to write reliable XUASTC LDR-specific encoders and decoders using `.ktx2` files (other KTX2 formats and `.basis` containers are out of scope). For additional Basis Universal KTX2 field-by-field notes see [KTX2 File Format Support Technical Details](KTX2-File-Format-Support-Technical-Details#7-xuastc-ldr-4x4-12x12); KTX2 itself is defined by the Khronos KTX 2.0 specification (cited here as "KTX2 §", version 2.0.4).

"Must" marks rules every valid file and writer follows. A file that breaks one is non-conforming; see [Reference Implementation Notes](#reference-implementation-notes-informative) for where the current C++ and Rust decoders are lenient or stricter.

# KTX2 Header and Level Index

The fixed **80-byte KTX2 header** (all multi-byte integers little-endian, KTX2 §3) has the following binary layout:

| Byte Offset | Type | Field | Required Value / Rule | Decoder Action on Violation |
|---:|---|---|---|---|
| `0..11` | `u8[12]` | `identifier` | `0xAB, 0x4B, 0x54, 0x58, 0x20, 0x32, 0x30, 0xBB, 0x0D, 0x0A, 0x1A, 0x0A` | MUST reject |
| `12..15` | `u32` | `vkFormat` | `0` (`VK_FORMAT_UNDEFINED`) | MUST reject |
| `16..19` | `u32` | `typeSize` | `1` | MUST reject |
| `20..23` | `u32` | `pixelWidth` | `1..16384` | MUST reject |
| `24..27` | `u32` | `pixelHeight` | `1..16384` | MUST reject |
| `28..31` | `u32` | `pixelDepth` | `0` (2D textures only) | MUST reject |
| `32..35` | `u32` | `layerCount` | `0..65535` (`0` = non-array, 1 layer) | MUST reject |
| `36..39` | `u32` | `faceCount` | `1` or `6` (`6` requires `pixelWidth == pixelHeight`) | MUST reject |
| `40..43` | `u32` | `levelCount` | `1..min(16, floor(log2(max(pixelWidth, pixelHeight))) + 1)` | MUST reject |
| `44..47` | `u32` | `supercompressionScheme` | `5` (`KTX2_SS_XUASTC_LDR`), or legacy `1` (`KTX2_SS_BASISLZ`) | MUST reject other values (MUST accept `1` and `5`) |
| `48..51` | `u32` | `dfdByteOffset` | `80 + 24 * levelCount` | MUST reject |
| `52..55` | `u32` | `dfdByteLength` | `44` (writers: single-sample basic DFD; decoders must also accept 2-sample `60`) | MUST reject other values (MUST accept `44` and `60`) |
| `56..59` | `u32` | `kvdByteOffset` | `0` if `kvdByteLength == 0`, else `dfdByteOffset + dfdByteLength` | MUST reject |
| `60..63` | `u32` | `kvdByteLength` | Key/Value Data length in bytes | MUST reject if out-of-bounds |
| `64..71` | `u64` | `sgdByteOffset` | `align_up(meta_end, 8)` (`sgdByteLength` is always `>= 8` for XUASTC LDR) | MUST reject (incl. non-zero `sgdPadding`) |
| `72..79` | `u64` | `sgdByteLength` | `levelCount * max(layerCount, 1) * faceCount * (12` or legacy `8)` | MUST reject |

Immediately following at byte `80` is the **Level Index**: `levelCount` consecutive **24-byte entries** (little-endian, KTX2 §3.9.7), indexed `0` (largest base mip) through `levelCount - 1` (smallest mip):

| Byte Offset | Type | Field | Required Value / Rule | Decoder Action on Violation |
|---:|---|---|---|---|
| `0..7` | `u64` | `byteOffset` | Absolute file offset (`>= 80`); level payloads in the file are laid out smallest level (`levelCount - 1`) first down to level `0` | MUST reject non-contiguous / out-of-bounds levels; MUST accept (ignore) trailing bytes after level `0` |
| `8..15` | `u64` | `byteLength` | `> 0`; tightly packed after SGD with no `mipPadding` | MUST reject |
| `16..23` | `u64` | `uncompressedByteLength` | `0` for XUASTC LDR | MUST reject |

- `vkFormat` must be `VK_FORMAT_UNDEFINED` (0) and `typeSize` must be `1` (KTX2 §3.2, §3.3, §4.2).
- `supercompressionScheme`: writers must use `KTX2_SS_XUASTC_LDR` (5). KTX2 2.0.4 lists value 5 as reserved for KTX use (§3.8, Table 2); its assignment for XUASTC LDR is being coordinated with Khronos. Files written by basisu v2.0 used `KTX2_SS_BASISLZ` (1) with an older 8-byte seek table and `bytesPlane0 = 0` (see [below](#the-seek-table-supercompression-global-data)); decoders must also accept these legacy scheme `1` files.
- `pixelWidth` and `pixelHeight` >= 1, `pixelDepth` = 0, `faceCount` 1 or 6 (6: square), and `1 <= levelCount <= floor(log2(max(pixelWidth, pixelHeight))) + 1` (KTX2 §3.4, §3.6, §3.7).
- **Contiguous section layout:** the DFD immediately follows the Level Index (`dfdByteOffset == 80 + 24 * levelCount`); if `kvdByteLength == 0` then `kvdByteOffset == 0`, otherwise `kvdByteOffset == dfdByteOffset + dfdByteLength`; the SGD immediately follows on the next 8-byte boundary (`sgdByteOffset == align_up(meta_end, 8)`) with all `0..7` bytes of `sgdPadding` zero-filled; and the mipmap levels immediately follow the SGD.
- Level Index (KTX2 §3.9.7): every level's `byteLength` > 0 and `uncompressedByteLength` = 0. The levels follow the supercompression global data, smallest level (`levelCount - 1`) first to largest (`0`), tightly packed with no `mipPadding` between them (KTX2 §2, §3.13, §3.13.2: supercompressed levels have none).

## Normative Container and Validation Limits

To prevent out-of-bounds reads, integer overflow/truncation on 32-bit targets, shift-overflow panics, and excessive memory allocation on non-conformant containers, conforming XUASTC LDR KTX2 decoders must enforce the following limits and validation order:

- **File size limit:** `file_size <= 2^32 - 1` (`UINT32_MAX`, `4 GiB - 1`).
- **Dimension limits:** `1 <= pixelWidth <= 16384` and `1 <= pixelHeight <= 16384`.
- **Level count limit:** `1 <= levelCount <= min(16, floor(log2(max(pixelWidth, pixelHeight))) + 1)`. Enforcing `levelCount <= 16` guarantees every level index `p` satisfies `0 <= p < 16`, preventing undefined / panicking shifts (`pixelWidth >> p` with `p >= 32`).
- **Layer count limit:** `layerCount <= 65535` (`0` means a non-array texture with 1 layer).
- **Key/Value entry limit:** At most `4,096` Key/Value entries (`BASISU_MAX_KEY_VALUE_ENTRIES`).
- **Per-image block limit:** `total_blocks <= 16,777,216` (`2^24`, `DEFAULT_MAX_BLOCKS`, matching `16384 × 16384` at `4×4` blocks).
- **Bounds-Before-Read Mandate:** Every section range (`dfd`, `kvd`, `sgd`, `sgdPadding`, every `levels[p]`, and every seek-table slice) must be checked in **overflow-safe 64-bit arithmetic** (`ofs <= file_size && len <= file_size - ofs`, without silently truncating 64-bit offsets/lengths to 32-bit `usize` on 32-bit targets) **before** reading or indexing any bytes in that range. In particular, decoders must verify `meta_end <= expected_sgd_offset` and `sgdByteOffset <= file_size && sgdByteLength <= file_size - sgdByteOffset` *before* inspecting `sgdPadding` bytes `[meta_end .. expected_sgd_offset)`, and must reject any seek-table entry with `m_slice_byte_length == 0` or `(uint64_t)m_slice_byte_offset + (uint64_t)m_slice_byte_length > levels[level_index].byteLength` (per-level bounds, even if the slice would still fit within total `file_size`).
- **`ExpectedLayout`-Before-Zstd Mandate:** Before allocating or decompressing any Zstd side section or block/pixel output buffer for an image, decoders must parse the image's [System Header](XUASTC-LDR-Specification#system-header) (and validate stripe headers for syntaxes `3..5`) and cross-check its `(block_width, block_height)` and block counts `(num_blocks_x, num_blocks_y)` against the KTX2 DFD and KTX2 level dimensions.

# The Seek Table (Supercompression Global Data)

The supercompression global data (KTX2 §3.12) is a seek table: one 12-byte entry per KTX2 image, all little endian.

```
struct ktx2_slice_offset_len_desc_std    // 12 bytes
{
    uint32_t m_slice_byte_offset;  // offset of the image's level bitstream from its level's levels[p].byteOffset
    uint32_t m_slice_byte_length;  // size of the image's level bitstream, > 0
    uint32_t m_profile;            // the bitstream's byte 0 | (1 << 8)
};

image_index = level_index * max(layerCount, 1) * faceCount + layer_index * faceCount + face_index
```

- For `supercompressionScheme = 5`, `sgdByteLength` must be exactly `levelCount × max(layerCount, 1) × faceCount × 12` (and `× 8` for legacy `supercompressionScheme = 1` files), and the table must start on the next 8-byte boundary after the key/value data, after zero padding (KTX2 §3.12.1).
- Image `image_index`'s level bitstream is the `m_slice_byte_length` bytes at file offset `levels[level_index].byteOffset + m_slice_byte_offset`. Writers must pack every image's slice tightly and non-overlapping inside its level's `[byteOffset, byteOffset + byteLength)`. Decoders must reject any entry with `m_slice_byte_length == 0` or `(uint64_t)m_slice_byte_offset + (uint64_t)m_slice_byte_length > levels[level_index].byteLength`, and MAY warn or ignore gaps or overlaps between distinct slices inside the same level (as C++, Rust, and C# do). Each entry's bitstream is one complete, independent [level bitstream](XUASTC-LDR-Stripes#level-syntax-byte): decoders must treat its `m_slice_byte_length` as the level size the [stripe container validation](XUASTC-LDR-Stripes#validation) and the profiles' size checks use.
- `m_profile`: the low 8 bits are the bitstream's byte 0 (the syntax, 0-5), bits 8-15 the codec variant (1), bits 16-31 zero. Writers must write it this way (see [KTX2 m_profile Values](XUASTC-LDR-Stripes#ktx2-m_profile-values)). Decoders dispatch on the bitstream's byte 0, not on `m_profile`.
- Legacy (basisu v2.0) files, `supercompressionScheme` 1 with the XUASTC LDR DFD: the same table with 8-byte entries (`m_slice_byte_offset`, `m_slice_byte_length`, no `m_profile`), so `sgdByteLength` = image count × 8.

# Data Format Descriptor

Writers must emit one 44-byte basic descriptor block (KTX2 §3.10; `dfdTotalSize = 44`, matching `dfdByteLength`, all multi-byte integers little-endian) with one sample. Decoders must also accept legacy/third-party 60-byte 2-sample basic DFDs (`dfdTotalSize = 60`, `descriptorBlockSize = 56`, validating the header and sample 0 identically and ignoring sample 1):

| Byte Offset / Bits | Field | Value | Decoder Action on Violation |
|---|---|---|---|
| `0..3` (`u32`) | `dfdTotalSize` | `44` (writers; decoders also accept `60`, must equal `dfdByteLength`) | MUST reject |
| `4..7` (`u32`: bits `0..16`, `17..31`), `8..11` (`u32`: bits `0..15`, `16..31`) | `vendorId`, `descriptorType`, `versionNumber`, `descriptorBlockSize` | `0`, `0`, `2`, `40` (`56` for 60-byte DFD; always `dfdTotalSize - 4`) | MUST reject |
| `12` (`u8`) | `colorModel` | 169 (`KTX2_KDF_DF_MODEL_XUASTC_LDR_INTERMEDIATE`, `0xA9`) | MUST reject |
| `13` (`u8`) | `colorPrimaries` | BT709/sRGB (1) by default; BT2020 (4) if the source is REC 2020 | MUST accept (ignore or warn) |
| `14` (`u8`) | `transferFunction` | `KHR_DF_TRANSFER_SRGB` (2) if the levels' [System Header](XUASTC-LDR-Specification#system-header) sRGB bit is 1, else `KHR_DF_TRANSFER_LINEAR` (1). XUASTC LDR permits only `1` or `2` (general KTX2 §3.10.1–§3.10.2 permits other values for non-XUASTC formats). | MUST reject values other than `1` or `2`; MUST accept sRGB/DFD mismatch (warn optional; decode using System Header sRGB bit) |
| `15` (`u8`) | `flags` | Bit 0 = `KHR_DF_FLAG_ALPHA_PREMULTIPLIED` (0 if straight alpha); bits 1–7 = 0. | MUST accept (ignore or warn on bits 1–7) |
| `16..19` (`4 × u8`) | `texelBlockDimension0`, `1`, `2`, `3` | ASTC block width − 1, block height − 1 (one of the 14 ASTC 2D block sizes, 4×4 to 12×12), `0`, `0`. | MUST reject invalid `(bw, bh)`; MAY warn or reject non-zero `dim2`/`dim3` |
| `20..27` (`8 × u8`) | `bytesPlane0..7` | `bytesPlane0 = 16` (`0` in legacy `supercompressionScheme = 1` files); `bytesPlane1..7 = 0`. | MUST accept (ignore or warn) |
| `28..29` (`u16`), `30` (`u8`) | sample 0 `bitOffset`, `bitLength` | `0`, `127` (128 − 1). | MUST accept (ignore or warn) |
| `31` (`u8`, word 7 bits `24..31`) | sample 0 `channelType` | Low 4 bits (`channelId = channelType & 0x0F`): `3` (`RGBA`) if the texture has alpha, else `0` (`RGB`); readers treat `3` and `5` (`RRRG`) as "has alpha" ([details](KTX2-File-Format-Support-Technical-Details#dfd---alpha-channel-determination)). High 4 bits (`channelType & 0xF0`, datatype qualifiers: linear/exponent/signed/float): must be `0`. | MUST accept (ignore or warn on qualifier bits) |
| `32..35` (`4 × u8`), `36..39` (`u32`), `40..43` (`u32`) | sample 0 `samplePosition0..3`, `sampleLower`, `sampleUpper` | `0, 0, 0, 0`, `0`, `0xFFFFFFFF`. | MUST accept (ignore or warn) |

The block size and sRGB flag are also in every level's System Header, which is what decoding uses:

- Every level's System Header block size must equal the DFD's.
- Every level's sRGB bit must match `transferFunction`. Decoders use the level's bit whenever they decode blocks to texels; the DFD tells a consumer of native ASTC output which `VK_FORMAT_ASTC_*_SRGB_BLOCK` or `*_UNORM_BLOCK` format to use.
- The DFD alpha signal is a per-file hint. Decoding uses each level's System Header alpha flag.
- **2-sample (60-byte) DFDs:** Legacy or third-party KTX2 files may carry a 60-byte basic DFD (`dfdTotalSize = 60`, `descriptorBlockSize = 56`, two 16-byte samples). Decoders must accept 60-byte DFDs, validating the header and sample 0 identically to a 44-byte DFD and ignoring sample 1.

# Level Dimensions

The KTX2 dimensions of level `p` are `max(1, pixelWidth >> p)` × `max(1, pixelHeight >> p)` (KTX2 §2, which gives the level's block counts as `max(1, ceil(floor(pixelWidth / 2^p) / block_width))` etc.). Writers must code exactly those dimensions in every image's System Header (and, for a striped container, in every stripe's header).

**Cropping and output-header precedence:** Decoders must validate matching block counts `(num_blocks_x, num_blocks_y)` (accepting streams whose System Header pixel dimensions differ slightly from the KTX2 level's `max(1, pixelWidth >> p)` × `max(1, pixelHeight >> p)` while having identical block counts — for example, KTX2 `10×10` vs. stream `12×12` at `4×4` blocks, both `3×3` blocks), and **the KTX2 level dimensions take precedence** for final RGBA8 cropping and `.astc` file header dimensions. CPU deblocking always operates on the full padded `num_blocks_x * block_width` × `num_blocks_y * block_height` grid first, before cropping to the KTX2 level dimensions.

# Key/Value Data

- **Binary entry wire layout (KTX2 §3.11):** When `kvdByteLength > 0`, the `[kvdByteOffset .. kvdByteOffset + kvdByteLength)` region consists of up to `4,096` consecutive entries consuming **all** `kvdByteLength` bytes — including the last entry's `valuePadding` (no leftover stray bytes, no duplicate keys). Each entry is: `u32_le keyAndValueByteLength` (`>= 2`), followed by `keyAndValueByteLength` bytes (`>= 1` non-NUL UTF-8 key bytes + `0x00` NUL terminator + `0..` raw value bytes, which may omit a trailing NUL as in `"1"`), followed by `(4 - (keyAndValueByteLength & 3)) & 3` `valuePadding` bytes that **must all be `0x00`**. Writers MUST emit valid UTF-8 keys sorted in Unicode code-point (UTF-8 byte) order; decoders MUST reject duplicate keys, malformed framing, or non-zero `valuePadding`, and MAY warn on or accept unsorted or non-UTF-8 keys (as C++, Rust, and C# do). *(Implementation note: track seen keys using borrowed zero-copy slices rather than cloning owned key buffers, avoiding redundant allocations on large KVD sections.)*
- `DeblockFilterID` (optional): `"1"` (optionally NUL terminated; readers check `len >= 1 && val[0] == '1' && (len == 1 || val[1] == 0x00)`, so `"1"`, `"1\0"`, and any NUL-terminated `"1\0..."` value resolve to filter ID 1; writers emit `"1\0"`) means the content was encoded for the 5-tap deblocking filter, filter ID 1; an absent key means no deblocking. Values other than those defined in [The DeblockFilterID KTX2 Key](Shader-and-In-Loop-Deblocking#the-deblockfilterid-ktx2-key) are reserved. It never changes the decoded ASTC blocks: it only tells a transcoder (when the caller passes neither deblocking decode flag) or a renderer whether to deblock. See [The DeblockFilterID KTX2 Key](Shader-and-In-Loop-Deblocking#the-deblockfilterid-ktx2-key) for the exact value parsing, and [Transcoder decode flags](Shader-and-In-Loop-Deblocking#transcoder-decode-flags).
- Every other key (`KTXwriter`, `KTXorientation`, `KTXanimData`, ...) has its standard KTX2 meaning (KTX2 §5) and no XUASTC LDR specific rule; see [Key Value Fields](KTX2-File-Format-Support-Technical-Details#key-value-fields). The key/value data must be well formed (KTX2 §3.11).

# Mipmaps, Arrays and Cubemaps

Every image (level, layer, face) is its own level bitstream with its own syntax byte: images are decoded independently, and any image may use any syntax (0-5) and any stripe count. By default the encoder codes levels with 64 or fewer blocks with the full arithmetic profile, whatever the file's profile (see [What the Reference Encoder Writes](XUASTC-LDR-Stripes#what-the-reference-encoder-writes)). Layers and faces follow KTX2 §4.1; `layerCount` 0 means one layer.

# Reference Implementation Notes (Informative)

This section summarizes where the current C++ transcoder (`ktx2_transcoder`), Rust decoder (`xuastc-dec`), and C# decoder (`BasisUniversal.XuastcDec`) differ from the strict container rules above on non-conforming files:

- **Supercompression scheme and file layout:** C++ `ktx2_transcoder::check_layout()`, Rust `xuastc-dec`, and C# `BasisUniversal.XuastcDec` all accept only `KTX2_SS_XUASTC_LDR` (5) and legacy `KTX2_SS_BASISLZ` (1) for XUASTC LDR, and hard-reject schemes 4 and 6, non-contiguous DFD/KVD/SGD/level layouts, misaligned SGD offsets, and non-zero `sgdPadding` (while accepting and ignoring trailing bytes after level 0).
- **Seek-table slice bounds:** C++ `ktx2_transcoder::read_slice_offset_len_global_data()`, Rust `xuastc-dec`, and C# `BasisUniversal.XuastcDec` all enforce the strict per-level bound, rejecting any seek-table entry with `m_slice_byte_length == 0` or `(uint64_t)m_slice_byte_offset + (uint64_t)m_slice_byte_length > levels[level_index].byteLength` (even if the slice would still fit within total `file_size`).
- **DFD validation:** C++ `ktx2_transcoder`, Rust `xuastc-dec`, and C# `BasisUniversal.XuastcDec` all accept both 44-byte (1-sample) and 60-byte (2-sample) DFDs for XUASTC LDR (ignoring sample 1; Rust and C# emit a warning on 2-sample DFDs), hard-reject invalid `vendorId`/`descriptorType`/`versionNumber`/`descriptorBlockSize`, and ignore (C++) or warn on (Rust/C#) unusual auxiliary DFD fields (`flags`, `texelBlockDimension2..3`, `bytesPlane0..7`, `bitOffset`, `bitLength`, `channelType` qualifier bits, `samplePosition0..3`, `sampleLower`, `sampleUpper`). The reference C++ encoder currently always writes `flags = 0`.
- **sRGB vs. DFD `transferFunction`:** none of C++, Rust, or C# rejects a mismatch; all decode blocks to texels using the level's System Header sRGB bit (Rust and C# expose warning checks for mismatches).
- **Level dimensions:** C++, Rust, and C# all validate that the stream header's block counts (`num_blocks_x`, `num_blocks_y`) match the KTX2 level's block counts rather than requiring exact pixel-dimension equality (e.g., KTX2 `10×10` vs. stream `12×12` at `4×4` blocks is accepted), and all use the KTX2 level dimensions for final RGBA8 cropping and `.astc` output headers.
