*This document is up to date as of Basis Universal v3.00 (the upcoming v3.0 release). There is also the [previous v2.0 version](https://github.com/BinomialLLC/basis_universal/wiki/KTX2-File-Format-Support-Technical-Details-for-basisu-v2.0).*

# Table of Contents

- [Intro](#intro)
- [Useful External References](#useful-external-references)
- [Khronos KTX-Software Codec Support Status](#khronos-ktx-software-codec-support-status)
- [KTX2 Validation, DFDs, and `vk_format` values](#ktx2-validation-dfds-and-vk_format-values)
  - [Strict Header and Layout Checks (v3.0)](#strict-header-and-layout-checks-v30)
- [Basis Universal Formats](#basis-universal-formats)
  - [1. ETC1S](#1-etc1s)
  - [2. UASTC LDR 4x4](#2-uastc-ldr-4x4)
  - [3. UASTC HDR 4x4](#3-uastc-hdr-4x4)
  - [4. ASTC HDR 6x6](#4-astc-hdr-6x6)
  - [5. UASTC HDR 6x6i (intermediate)](#5-uastc-hdr-6x6i-intermediate)
  - [6. ASTC LDR 4x4-12x12](#6-astc-ldr-4x4-12x12)
  - [7. XUASTC LDR 4x4-12x12](#7-xuastc-ldr-4x4-12x12)
  - [8. XUBC7](#8-xubc7)
- [Standard BC1-5/BC7/BC6H KTX2 Files (read-only)](#standard-bc1-5bc7bc6h-ktx2-files-read-only)
- [Standard ASTC HDR 4x4 KTX2 Files (read-only)](#standard-astc-hdr-4x4-ktx2-files-read-only)
- [Standard ASTC HDR 5x4-12x12 KTX2 Files (read-only)](#standard-astc-hdr-5x4-12x12-ktx2-files-read-only)
- [DFD - Linear vs. sRGB Determination](#dfd---linear-vs-srgb-determination)
- [DFD - REC 2020/BT2100 Color Gamut Determination](#dfd---rec-2020bt2100-color-gamut-determination)
- [DFD - Alpha Channel Determination](#dfd---alpha-channel-determination)
- [Key Value Fields](#key-value-fields)
  - [HDR Range (KTX_map_range)](#hdr-range-ktx_map_range)
  - [Compressor Version](#compressor-version)
  - [Texture Orientation](#texture-orientation)
  - [Deblocking Filter ID](#deblocking-filter-id)
  - [HDR Upconversion Nit Multiplier](#hdr-upconversion-nit-multiplier)
  - [HDR Upconversion sRGB to Linear Flag](#hdr-upconversion-srgb-to-linear-flag)
- [Using the basisu command line tool to dump basic KTX2 header info](#using-the-basisu-command-line-tool-to-dump-basic-ktx2-header-info)
- [Using the KTX command line tool to validate KTX2 files](#using-the-ktx-command-line-tool-to-validate-ktx2-files)

# Intro

KTX™ is a trademark of [The Khronos Group Inc.](https://www.khronos.org/ktx/)

The Basis Universal transcoder only supports reading compressed texture data from .KTX2 container files in the below specific formats. Our transcoder is not yet a general purpose .KTX2 reader. However, for standard ASTC LDR 4x4-12x12 (all 14 standard ASTC block sizes, UNORM or sRGB variants), and standard ASTC HDR at all 14 standard ASTC block sizes (4x4-12x12 SFLOAT, including 6x6), the transcoder fully supports ASTC LDR/HDR blocks: i.e. blocks created by our encoder or external encoders such as ARM's astcenc, Intel's ispc_texcomp, etc.

The transcoder also reads standard **BC1, BC2, BC3, BC4, BC5 and BC7** (LDR) and **BC6H UFLOAT** (HDR) .KTX2 files, such as those written by Khronos KTX-Software (`ktx create`), and transcodes them to the same formats the [DDS transcoder](https://github.com/BinomialLLC/basis_universal/wiki/DDS-Transcoder) offers for the same BC data. With ASTC LDR 4x4-12x12, that covers both major families of compressed LDR GPU texture formats. basisu's compressor doesn't produce them (they aren't .basis/supercompressed formats), but the companion tool [basisu_pack](https://github.com/BinomialLLC/basis_universal/wiki/basisu_pack-Command-Line-Tool) writes them, along with ASTC, ETC, PVRTC1 and uncompressed .KTX2 files. See [Standard BC1-5/BC7/BC6H KTX2 Files](#standard-bc1-5bc7bc6h-ktx2-files-read-only).

The transcoder also reads standard **ASTC HDR 4x4** (`ASTC_4x4_SFLOAT_BLOCK`) .KTX2 files written by any encoder, e.g. ARM's astcenc output wrapped with `ktx create --raw` (header stripped, `--width`/`--height` given), PVRTexTool or basisu_pack: see [Standard ASTC HDR 4x4 KTX2 Files](#standard-astc-hdr-4x4-ktx2-files-read-only). The other 12 ASTC HDR block sizes, **5x4 to 12x12** (`ASTC_5x4_SFLOAT_BLOCK` ... `ASTC_12x12_SFLOAT_BLOCK`), are read too, from any encoder (e.g. astcenc + `ktx create --raw`, or PVRTexTool): see [Standard ASTC HDR 5x4-12x12 KTX2 Files](#standard-astc-hdr-5x4-12x12-ktx2-files-read-only).

To decode standard .KTX2 files to images (including the formats the transcoder doesn't read: ETC/EAC, PVRTC, signed BC4/BC5 SNORM and BC6H SFLOAT, and the uncompressed formats), use [basisu_unpack](https://github.com/BinomialLLC/basis_universal/wiki/basisu_unpack-Command-Line-Tool).

---

# Useful External References

- [KTX-Software-Binomial-Fork](https://github.com/BinomialLLC/KTX-Software-Binomial-Fork/)
- [Khronos Data Format Specification v1.4.0](https://registry.khronos.org/DataFormat/specs/1.4/dataformat.1.4.pdf)
- [Khronos KTX2 File Format Specification](https://registry.khronos.org/KTX/specs/2.0/ktxspec.v2.html)
- [dfdutils](https://github.com/KhronosGroup/dfdutils)
- [Vulkan Buffer and Image Formats](https://docs.vulkan.org/spec/latest/chapters/formats.html)
- The raw Khronos [ASTC spec](https://raw.githubusercontent.com/KhronosGroup/DataFormat/refs/heads/main/astc.txt) document (astc.txt). It's recommended that this spec is used by developers working on low-level ASTC decoders/encoders, due to known ASTC bugs and errata. See more [technical info here](https://github.com/BinomialLLC/basis_universal/wiki/List-of-Available-Software-ASTC-Decoders).
- [ASTC Texture Format Specification v1.1](https://registry.khronos.org/DataFormat/specs/1.1/dataformat.1.1.html#ASTC) or [ASTC Texture Format Specification v1.4](https://registry.khronos.org/DataFormat/specs/1.4/dataformat.1.4.pdf?utm)

---

# Khronos KTX-Software Codec Support Status

KTX-Software supports the following supercompressed codecs:

BasisU Codec Name    | KTX-Software Name
---------------------|-----------------------
ETC1S | "basis-lz"
UASTC LDR 4x4 | "uastc" or "uastc-ldr-4x4"
UASTC HDR 4x4 | "uastc-hdr-4x4" 
UASTC HDR 6x6i | "uastc-hdr-6x6i"

Our non-supercompressed ASTC formats, such as ASTC LDR 4x4-12x12 and ASTC HDR 6x6, are also supported for validation (using the `info` or `validate` command) or extraction by `ktx` (using the `extract` command). (Older `ktx` builds couldn't extract plain ASTC HDR 6x6; KTX-Software v5.0.0-rc2 can.)

See the `ktx` tool's `create` command help text:

```
>ktx create --help

...

      --encode <codec>          Encode the created KTX file. Case insensitive.
                                Possible options are: basis-lz | uastc | uastc-ldr-4x4 |
                                uastc-hdr-4x4 | uastc-hdr-6x6i
```

The `ktx` tool's `info` and `validate` commands accept our generated .KTX2 files in every format except these, which fail validation as expected:

- **XUASTC LDR** and **XUBC7**: their supercompression schemes (5 and 6) aren't in the KTX 2.0 specification yet, so `ktx validate` reports `error-3019` (invalid supercompressionScheme) and `error-4009` (`uncompressedByteLength` 0 with `VK_FORMAT_UNDEFINED`).
- **ASTC LDR 4x4-12x12 with alpha**, as written by `basisu` and [basisu_pack](https://github.com/BinomialLLC/basis_universal/wiki/basisu_pack-Command-Line-Tool): `error-6101` and `error-6028` (the DFD sample's channelId is 3, not `KHR_DF_CHANNEL_ASTC_DATA`). This is a known, deliberate deviation: the KTX2 DFD has no standard way to say that ASTC data has alpha, so we write channelId 3 (`KTX2_DF_CHANNEL_UASTC_RGBA`) for ASTC LDR files with alpha. See [DFD - Alpha Channel Determination](#dfd---alpha-channel-determination). ASTC LDR files without alpha write the standard channelId 0 and validate. (libktx still loads the files with alpha, with a "does not conform" warning.)

`basisu` can introspect, transcode and unpack .KTX2 files generated by `ktx` (in the codec formats we support).

Our XUASTC LDR and XUBC7 supercompressed formats are not standardized yet; Khronos standardization efforts are ongoing.

Example `ktx` command lines for UASTC HDR 4x4 and UASTC HDR 6x6i:

```
ktx create --format R16G16B16_SFLOAT --generate-mipmap --zstd 2 --encode uastc-hdr-4x4 desk.exr 1.ktx2
ktx create --format R16G16B16_SFLOAT --generate-mipmap --encode uastc-hdr-6x6i desk.exr 2.ktx2
```

For LDR sRGB images using the `ktx` tool, be sure to use `--format R8G8B8_SRGB`, not the `UNORM` variants which can cause a destructive sRGB->linear conversion before compression (which in 8-bit loses an enormous amount of quality, essentially making the results unusable in practice).

Note if you want to build KTX-Software under Windows with Visual Studio/MSVC using `cmake` to create the .SLN, we had to pass in `-D KTX_FEATURE_TOOLS=ON` to `cmake` to get the command line tools (like `ktx`) to build. (Otherwise the command line tools won't be in the generated solution.)

The `extract` command (or `extract --all`) can be used to unpack a KTX2 file to individual image files.

# KTX2 Validation, DFD's, and `vk_format` values

This document assumes familiarity with the [KTX2 container format](https://www.khronos.org/ktx/), Khronos Data Format Descriptors (DFDs), and GPU block-compressed texture formats. The Khronos [KTX-Software](https://github.com/KhronosGroup/KTX-Software) `ktx` (or `btx` in our [fork with fixes](https://github.com/BinomialLLC/KTX-Software-Binomial-Fork)) "info" command can be used to validate and display detailed file information about our written .KTX2 files. Alternatively, `basisu -validate file.ktx2` can be used too.

To see exactly how the compressor creates the output KTX2 file's DFD, see [encoder/basisu_comp.cpp](https://github.com/BinomialLLC/basis_universal/blob/master/encoder/basisu_comp.cpp), method `basis_compressor::get_dfd()`.

In the KTX2 header, the `vk_format` field must be `KTX2_UNDEFINED` (0), or one of these values:

```
// vk_format's the basisu v3.0 transcoder reads:

// ASTC HDR 4x4 - used by UASTC HDR 4x4 (DFD color model 167, constrained for fast transcoding to BC6H) and by standard ASTC HDR 4x4 (DFD color model 162)
uint32_t KTX2_FORMAT_ASTC_4x4_SFLOAT_BLOCK = 1000066000;

// ASTC HDR 6x6
uint32_t KTX2_FORMAT_ASTC_6x6_SFLOAT_BLOCK = 1000066004;

// Standard ASTC HDR 5x4-12x12 (DFD color model 162, KTX2-read-only; see "Standard ASTC HDR 5x4-12x12 KTX2 Files" below)
uint32_t KTX2_FORMAT_ASTC_5x4_SFLOAT_BLOCK = 1000066001;
uint32_t KTX2_FORMAT_ASTC_5x5_SFLOAT_BLOCK = 1000066002;
uint32_t KTX2_FORMAT_ASTC_6x5_SFLOAT_BLOCK = 1000066003;
uint32_t KTX2_FORMAT_ASTC_8x5_SFLOAT_BLOCK = 1000066005;
uint32_t KTX2_FORMAT_ASTC_8x6_SFLOAT_BLOCK = 1000066006;
uint32_t KTX2_FORMAT_ASTC_8x8_SFLOAT_BLOCK = 1000066007;
uint32_t KTX2_FORMAT_ASTC_10x5_SFLOAT_BLOCK = 1000066008;
uint32_t KTX2_FORMAT_ASTC_10x6_SFLOAT_BLOCK = 1000066009;
uint32_t KTX2_FORMAT_ASTC_10x8_SFLOAT_BLOCK = 1000066010;
uint32_t KTX2_FORMAT_ASTC_10x10_SFLOAT_BLOCK = 1000066011;
uint32_t KTX2_FORMAT_ASTC_12x10_SFLOAT_BLOCK = 1000066012;
uint32_t KTX2_FORMAT_ASTC_12x12_SFLOAT_BLOCK = 1000066013;

// ASTC LDR 4x4-12x12 (UNORM and sRGB variants)
uint32_t KTX2_FORMAT_ASTC_4x4_UNORM_BLOCK = 157, KTX2_FORMAT_ASTC_4x4_SRGB_BLOCK = 158;
uint32_t KTX2_FORMAT_ASTC_5x4_UNORM_BLOCK = 159, KTX2_FORMAT_ASTC_5x4_SRGB_BLOCK = 160;
uint32_t KTX2_FORMAT_ASTC_5x5_UNORM_BLOCK = 161, KTX2_FORMAT_ASTC_5x5_SRGB_BLOCK = 162;
uint32_t KTX2_FORMAT_ASTC_6x5_UNORM_BLOCK = 163, KTX2_FORMAT_ASTC_6x5_SRGB_BLOCK = 164;
uint32_t KTX2_FORMAT_ASTC_6x6_UNORM_BLOCK = 165, KTX2_FORMAT_ASTC_6x6_SRGB_BLOCK = 166;
uint32_t KTX2_FORMAT_ASTC_8x5_UNORM_BLOCK = 167, KTX2_FORMAT_ASTC_8x5_SRGB_BLOCK = 168;
uint32_t KTX2_FORMAT_ASTC_8x6_UNORM_BLOCK = 169, KTX2_FORMAT_ASTC_8x6_SRGB_BLOCK = 170;
uint32_t KTX2_FORMAT_ASTC_10x5_UNORM_BLOCK = 173, KTX2_FORMAT_ASTC_10x5_SRGB_BLOCK = 174;
uint32_t KTX2_FORMAT_ASTC_10x6_UNORM_BLOCK = 175, KTX2_FORMAT_ASTC_10x6_SRGB_BLOCK = 176;
uint32_t KTX2_FORMAT_ASTC_8x8_UNORM_BLOCK = 171, KTX2_FORMAT_ASTC_8x8_SRGB_BLOCK = 172;  // note the ASTC block size enum order differences between basisu and vkFormat
uint32_t KTX2_FORMAT_ASTC_10x8_UNORM_BLOCK = 177, KTX2_FORMAT_ASTC_10x8_SRGB_BLOCK = 178;
uint32_t KTX2_FORMAT_ASTC_10x10_UNORM_BLOCK = 179, KTX2_FORMAT_ASTC_10x10_SRGB_BLOCK = 180;
uint32_t KTX2_FORMAT_ASTC_12x10_UNORM_BLOCK = 181, KTX2_FORMAT_ASTC_12x10_SRGB_BLOCK = 182;
uint32_t KTX2_FORMAT_ASTC_12x12_UNORM_BLOCK = 183, KTX2_FORMAT_ASTC_12x12_SRGB_BLOCK = 184;

// Standard BC1-5/BC7 and BC6H UFLOAT (KTX2-read-only; see "Standard BC1-5/BC7/BC6H KTX2 Files" below).
// Vulkan names and values (the library's own constants are cKTX2_VK_BC1_RGB_UNORM etc.):
VK_FORMAT_BC1_RGB_UNORM_BLOCK = 131, VK_FORMAT_BC1_RGB_SRGB_BLOCK = 132
VK_FORMAT_BC1_RGBA_UNORM_BLOCK = 133, VK_FORMAT_BC1_RGBA_SRGB_BLOCK = 134
VK_FORMAT_BC2_UNORM_BLOCK = 135, VK_FORMAT_BC2_SRGB_BLOCK = 136
VK_FORMAT_BC3_UNORM_BLOCK = 137, VK_FORMAT_BC3_SRGB_BLOCK = 138
VK_FORMAT_BC4_UNORM_BLOCK = 139
VK_FORMAT_BC5_UNORM_BLOCK = 141
VK_FORMAT_BC6H_UFLOAT_BLOCK = 143
VK_FORMAT_BC7_UNORM_BLOCK = 145, VK_FORMAT_BC7_SRGB_BLOCK = 146
```

If `vk_format` is not `KTX2_UNDEFINED`, the transcoder expects the block data to be bit-compatible with the corresponding Vulkan/Khronos texture format, and the DFD must not contradict it. (Also, as a side note: in practice we've seen at least one major KTX2 reader ignore the DFD entirely, and only pay attention to the `vk_format`.)

For every format, `ktx2_transcoder::init()` also rejects a header whose `levelCount` is:

- `0`: KTX2 section 3.7 allows 0 ("generate the mipmaps at load time") only for formats that aren't block-compressed, and every format the transcoder reads is.
- larger than the full mip chain for the base image: at most floor(log2(max(`pixelWidth`, `pixelHeight`, `pixelDepth`))) + 1 levels (section 3.7), the bit length of the largest dimension, computed with exact integer math (e.g. 1x1 allows 1 level, 8x8 4, 61x37 6, 256x1 and 257x257 9, 16384x16384 15). The dimensions are in pixels, whatever the block size.

Such a file is malformed, not clamped. `basisu_unpack`'s own KTX2 reader (which reads the standard formats, BC and ASTC included, not only the ones the transcoder doesn't read) applies the same rule ("KTX2: N mip levels, more than the full chain (M) for WxH"), to Basis Universal KTX2 files too. So `basisu_unpack` reports that error, or another specific header error (1D, 3D, zero size, faceCount, non-square cubemap faces, typeSize), for such a file rather than only saying to read it with the transcoder. The Rust `xuastc-dec` KTX2 reader applies the same rule.

The Key/Value Data section (KTX2 section 3.11) must be well formed too, or `ktx2_transcoder::init()` rejects the file as malformed:

- **Offset:** `kvdByteOffset` must be 0 when `kvdByteLength` is 0 (section 3.9.3), and otherwise can't point inside the 80-byte header.
- **Entries:** every entry needs a `keyAndValueByteLength` of at least 2 that fits and a key of at least 1 byte (section 3.11.1: "a 1 byte key plus its NUL terminator", so an empty key is malformed even with a value), and a NUL-terminated key (section 3.11.2).
- **Padding:** every entry needs its `valuePadding`: 0-3 bytes so the next byte is at a **file** offset that is a multiple of 4, each of value 0x00 (section 3.11.3: "Contains between 0 and 3 bytes of value 0x00"; a non-zero padding byte is malformed in v3.0; earlier versions accepted it).
- **Exact length:** the entries and their padding must cover `kvdByteLength` exactly, and `kvdByteLength` must also equal section 3.11's sum over the entries of 4 + `keyAndValueByteLength` rounded up to a multiple of 4 ("Any file that does not meet the above condition is invalid"). In v3.0 that includes: no bytes may be left over after the last entry and its padding (1-4 stray bytes, e.g. a lone 4-byte length with no entry, which earlier versions ignored).
- **No duplicate keys:** no key may appear twice (section 3.11: "Keys must not appear more than once"). This is new in v3.0; earlier versions used the first one.
- **Alignment:** the spec states no alignment rule for `kvdByteOffset`, and none is checked on its own. But sections 3.11 and 3.11.3 can only both hold when the entries start at 4-byte aligned file offsets (section 3.10.5's DFD blocks are multiples of 4 bytes, which "guarantees that the following keyAndValueByteLength will be aligned"), so Key/Value Data with entries at an unaligned offset is malformed with either padding.
- **DFD sizes:** the DFD's `dfdTotalSize` must equal the header's `dfdByteLength` (sections 3.9.2 and 3.10.4: "dfdByteLength must equal dfdTotalSize"), and with Key/Value Data it must also equal `kvdByteOffset` - `dfdByteOffset` (section 3.10.4; without it `kvdByteOffset` is 0, section 3.9.3, and this isn't checked).

No KTX2 file we've seen from any writer is rejected by any of the enforced rules above: a scan of all 22,742 KTX2 files in our test corpora, from 22 writers (Basis Universal 1.15-2.60, basisu_pack, KTX-Software `ktx`/`toktx`/`ktxsc` 4.0-5.0, PVRTexLib 5.7.1, gltfpack and others), found none (in particular, none with stray bytes or a duplicate key).

Two spec rules are deliberately not enforced by readers:

- **Key order:** writers must sort the keys by Unicode code point (section 3.11), but readers accept unsorted keys: `ktx2_transcoder` and `basisu_unpack` silently, the Rust `xuastc-dec` with a warning (`Warning::KvdKeyOrder`).
- **UTF-8:** keys must be UTF-8 (section 3.11.2), but readers accept keys that aren't valid UTF-8: the C++ readers silently, `xuastc-dec` with a warning (`Warning::KvdKeyNotUtf8`).

**The other readers.** `basisu_unpack`'s own KTX2 reader applies the same rules, whatever the Key/Value Data's size: over the `-max_kvd_bytes` limit (128 KB by default) it doesn't keep or list the entries, but it still checks all of them, duplicates included. (Its 65,536-entry skip applies only to KTX1 files.) Its error messages:

- "KTX2: N stray bytes at the end of the key/value data"
- "KTX2: key ... appears N times"
- "KTX2: the last key/value entry isn't padded to a 4-byte file offset"
- "KTX2: the key/value entry at offset N is 1 byte"
- "KTX2: the key/value entry at offset N has no NUL after its key"
- "KTX2: kvdByteOffset is N but kvdByteLength is 0"
- "KTX2: kvdByteOffset N (M bytes) is inside the 80 byte header"
- "KTX2: the key/value entry at offset N has an empty key"
- "KTX2: the key/value entry at offset N has a non-zero padding byte (0xV at offset O)"
- "KTX2: kvdByteLength N doesn't match its entries (M bytes by KTX2 section 3.11): the key/value data starts at offset O, not a multiple of 4"
- "KTX2: dfdTotalSize is N, but kvdByteOffset - dfdByteOffset is M (KTX2 section 3.10.4: they must be equal)" and "KTX2: dfdTotalSize is N, but dfdByteLength is M (KTX2 sections 3.9.2 and 3.10.4: they must be equal)"

More about `basisu_unpack`:

- It checks a Basis Universal KTX2 file's DFD sizes (the two section 3.10.4 rules) and Key/Value Data too, so for a malformed one it reports that error rather than only saying to read the file with the transcoder.
- Like the transcoder and `xuastc-dec`, it counts the padding from the start of the file.
- For KTX1 files stray bytes, a missing final padding and duplicate keys stay warnings, and an empty key is accepted (KTX1 key/value data always starts at file offset 64, so its padding is the same either way).

The Rust `xuastc-dec` KTX2 reader rejects them too (`Ktx2Error::KvdTrailingBytes`, `Ktx2Error::KvdDuplicateKey`, `Ktx2Error::KvdEmptyKey`, `Ktx2Error::KvdPaddingNotZero`, `Ktx2Error::KvdLengthMismatch`, `Ktx2Error::KvdOffsetWithoutLength`, `Ktx2Error::RegionOffsetTooLow`, `Ktx2Error::DfdKvdGap`, `Ktx2Error::DfdTotalSizeMismatch`).

**Writing.** The encoder writes the Key/Value Data the same way (in v3.0, `basisu::check_and_dedup_key_values()` in `basisu_enc`):

- **Order and duplicates:** the entries are sorted by the Unicode code points of their keys (section 3.11; a byte-wise unsigned compare of the NUL-terminated UTF-8 keys, which is the same order), and no key is written twice. A key/value pair given twice with the same value (in `basis_compressor_params::m_key_values` or `basis_compress_extra_params::m_key_values`) is written once. The same key with two different values fails the compression with an error naming the key (`process()` returns `cECFailedCreateBasisFile`, since the .basis file is always built first; `basis_compress_internal()` returns `nullptr`).
- **Keys and values:** a key must be at least 1 byte plus its NUL terminator with no other zero byte (sections 3.11.1 and 3.11.2: a key ends at its first NUL, so such a key would be written corrupt); a value may hold any bytes, NULs included.
- **Keys the writer adds itself:** `KTXwriter`, `KTXorientation` (with Y flip) and the LDR upconversion keys replace a caller's key of the same name. `KTXmapRange` (HDR) is checked like a caller key, so a caller's `KTXmapRange` equal to the writer's is written once and a different one fails with `cECFailedCreateKTX2File` (it would contradict the scale the data was encoded with).
- **.basis files:** the .basis key/values follow the same duplicate and key rules, in the caller's order (.basis has no order rule; there a caller's `KTXmapRange` or LDR upconversion key is kept and the writer's is skipped, as before).
- **Caller errors:** the failures above are caller errors: Debug builds assert first (`BASISU_ASSERT_CALLER_ERROR()`). The C API's `bu_comp_params_add_key_value()` replaces a key added before, so it can't produce a duplicate.
- **Reserved 0x7F keys:** without supercompression the KTX2 writer may add an alignment padding key (2, 6 or 14 bytes of 0x7F, value one 0 byte) so the mipmap levels start 16-byte aligned. So that a caller key can never collide with it, keys made only of 0x7F bytes are reserved, whatever the Key/Value Data's size: with KTX2 output `process()` fails with `cECFailedCreateKTX2File` ("key/value key of N 0x7F bytes is reserved: the KTX2 writer uses keys made only of 0x7F bytes to align the mipmap levels"), and `basis_compress_is_reserved_key()` (so `basis_compress_internal()` and `bu_comp_params_add_key_value()`) rejects them for any output.

**The 4096 key/value entry cap.** Since v3.0, Basis Universal caps the number of key/value entries at 4096 (`basist::BASISU_MAX_KEY_VALUE_ENTRIES`). The KTX 2.0 specification sets no limit; this is a sanity limit of our own. A KTX2 file with more than 4096 entries is rejected as malformed by `ktx2_transcoder::init()` and by `basisu_unpack`'s KTX2 reader ("more than 4096 key/value entries"), and the same cap applies to .basis files' key/value section (see the [.basis specification](https://github.com/BinomialLLC/basis_universal/wiki/.basis-File-Format-and-ETC1S-Texture-Video-Specification#43-keyvalue-extended-section)). The encoder refuses to write more than 4096 entries, counting the keys it adds itself (a caller error: Debug builds assert first, then compression fails). No file in our test corpora comes close: the most entries in any of them is 5.

## Strict Header and Layout Checks (v3.0)

Since v3.0, `ktx2_transcoder::init()` rejects every file that breaks a rule of the KTX 2.0 specification (version 2.0.4) that it can check from the header, level index, DFD, key/value data and supercompression global data. Malformed files are errors: they aren't clamped, repaired or read leniently, and a failed `init()` leaves the object empty, so nothing else can use a rejected file's header. **Some files that older transcoders loaded are now rejected.** Files written by Basis Universal, KTX-Software and the other writers in our test corpora (about 70,000 KTX2 files) are unaffected. The rules, besides the `levelCount` and Key/Value Data rules above:

- **Exact level sizes** (section 3.9.7), for the plain block formats (UASTC LDR 4x4, UASTC HDR 4x4, ASTC LDR, ASTC HDR and BC1-BC7): without supercompression, every level's `byteLength` and `uncompressedByteLength` must both equal the level's exact data size (all layers and faces, whole blocks); with Zstandard, `uncompressedByteLength` must. So a cubemap level that holds fewer than 6 faces, or a level with extra bytes, is rejected. The supercompressed Basis formats (ETC1S, UASTC HDR 6x6i, XUASTC LDR, XUBC7) have `uncompressedByteLength` 0; their level data is checked when it's decoded.
- **The supercompression scheme matches the format** (sections 3.8.1, 3.10.3): the plain block formats must use none (0) or Zstandard (2); ETC1S must use BasisLZ (1); UASTC HDR 6x6i must use its scheme (4) (or BasisLZ (1) in files basisu v1.6 and v2.0 wrote) and XUASTC LDR its scheme (5) (or BasisLZ (1) in files basisu v2.0 wrote); XUBC7 must use its scheme (6).
- **Supercompression global data** (sections 3.9.5, 3.9.6, 3.12.1): `sgdByteOffset` must be 0 when `sgdByteLength` is 0; schemes none and Zstandard have no global data; the global data must start on the next 8-byte boundary after the key/value data (or after the DFD if there's none), after 0-filled padding. For ETC1S, `sgdByteLength` must be exactly 20 + 20 × imageCount plus the endpoint, selector, tables and extended lengths, `extendedByteLength` must be 0 (Appendix C, C.6). Two ETC1S image descriptor rules are checked a step later, by `start_transcoding()` (when it decompresses the global data), not by `init()`: an image descriptor's alpha slice fields must be 0 in a file without alpha, and every slice must lie inside its level (C.7).
- **One DFD block, right after the level index** (sections 2, 3.10.5): `dfdByteOffset` must be exactly 80 + 24 × max(1, `levelCount`), with no bytes between the level index and the DFD, and the DFD must be exactly one Khronos basic descriptor block (vendorId 0, descriptorType 0, versionNumber 2, `descriptorBlockSize` = `dfdTotalSize` - 4).
- **Level order and padding** (sections 2, 3.13, 3.13.2): the levels must be stored smallest first, each right after the previous region. Without supercompression each level starts at a multiple of lcm(texel block size, 4), after 0 to lcm - 1 bytes of 0-filled `mipPadding`; with any supercompression scheme there's no `mipPadding`. Nothing else may lie between the levels.
- **Trailing bytes are accepted.** Bytes after level 0 (the last level in the file) are ignored, as Khronos' `ktx validate` does. Every level must still lie inside the file.

`basisu_unpack`'s own KTX2 reader applies the same rules (and a few more for the formats only it reads, such as `typeSize` and an `_SRGB` vkFormat's transfer function), as errors that cite the KTX2 section; it gives its usual trailing-bytes warning for bytes after level 0.

---

The supercompression field must be:

```
uint32_t KTX2_SS_NONE = 0; // data is raw
uint32_t KTX2_SS_BASISLZ = 1; // ETC1S, file must have global supercompressed data (sgd_byte_offset/sgd_byte_length must be valid)
uint32_t KTX2_SS_ZSTANDARD = 2; // data is Zstd compressed
uint32_t KTX2_SS_UASTC_HDR_6x6I = 4, // UASTC HDR 6x6i (picked by Khronos and supported by KTX-Software; not yet listed in KTX 2.0 spec v2.0.4)
uint32_t KTX2_SS_XUASTC_LDR = 5, // XUASTC LDR 4x4-12x12 (being coordinated with Khronos; not in KTX-Software yet)
uint32_t KTX2_SS_XUBC7 = 6 // XUBC7 (being coordinated with Khronos; not in KTX-Software yet)
```

Basis Universal doesn't currently support supercompression ID 3 (Deflate).

The transcoder supports 2D or cubemap textures, with or without mipmaps. Array textures of any type (2D/cubemap/texture video, with or without mipmaps) are supported. 3D textures are not supported (i.e. the header's `pixel_depth` must be 0). Cubemaps must have square dimensions.

# Basis Universal Formats

The table below summarizes the KTX2 container settings for each of the 8 formats Basis Universal reads and writes. All fields are little-endian. Each format is described in detail in the sections that follow.

| # | Format | `vk_format` | DFD color model | Block dims | Supercompression scheme | Alpha | Supercompression global data |
|---|--------|-------------|-----------------|-----------|-------------------------|-------|------------------------------|
| 1 | ETC1S | `UNDEFINED` (0) | ETC1S — 163 (0xA3) | 4x4 | BasisLZ (1) | optional | yes — compressed ETC1S codebooks |
| 2 | UASTC LDR 4x4 | `UNDEFINED` (0) | UASTC_LDR_4X4 — 166 (0xA6) | 4x4 | Zstd (2) or None (0) | optional | none |
| 3 | UASTC HDR 4x4 | `ASTC_4x4_SFLOAT` (1000066000) | UASTC_HDR_4X4 — 167 (0xA7) | 4x4 | Zstd (2) or None (0) | no | none |
| 4 | ASTC HDR 6x6 | `ASTC_6x6_SFLOAT` (1000066004) | ASTC — 162 (0xA2) | 6x6 | Zstd (2) or None (0) | no | none |
| 5 | UASTC HDR 6x6i | `UNDEFINED` (0) | UASTC_HDR_6X6_INTERMEDIATE — 168 (0xA8) | 6x6 | UASTC_HDR_6x6I (4) | no | yes — seek table |
| 6 | ASTC LDR 4x4-12x12 | `ASTC_*_UNORM`/`_SRGB` (157–184) | ASTC — 162 (0xA2) | 4x4–12x12 | Zstd (2) or None (0) | optional | none |
| 7 | XUASTC LDR 4x4-12x12 | `UNDEFINED` (0) | XUASTC_LDR_INTERMEDIATE — 169 (0xA9) | 4x4–12x12 | XUASTC_LDR (5) (or legacy BasisLZ (1)) | optional | yes — seek table |
| 8 | XUBC7 | `UNDEFINED` (0) | XUBC7 — 170 (0xAA) | 4x4 | XUBC7 (6) | optional | yes — seek table |

Notes:
- **Alpha:** "optional" means alpha presence is signaled per file — ETC1S via the DFD byte length (60 bytes = alpha), and the UASTC LDR / ASTC LDR / XUASTC LDR / XUBC7 family via the DFD `channelType` field (see [DFD - Alpha Channel Determination](#dfd---alpha-channel-determination); for standard ASTC LDR this signal is our own, non-standard deviation). "no" means the format does not carry an alpha channel.
- **Provisional values:** supercompression scheme 4 (UASTC HDR 6x6i) was picked by Khronos and is supported by KTX-Software, but isn't yet listed in KTX 2.0 spec v2.0.4. DFD color models 168–170 and supercompression schemes 5–6 are Basis Universal / vendor values still being coordinated with Khronos (each such section is marked accordingly).
- **Supercompression global data:** the seek table (`ktx2_slice_offset_len_desc_std` array) for the intermediate/supercompressed formats (5, 7, 8), the compressed codebooks for ETC1S (1), and none for the rest.

## 1. ETC1S

The `vk_format` field must be `KTX2_UNDEFINED`, and the DFD color model must be:

`
uint32_t KTX2_KDF_DF_MODEL_ETC1S = 163; // 0xA3
`

The block dimension fields in the DFD must be set to 4x4.

ETC1S textures may have an alpha channel (see below).

The supercompression type must be `KTX2_SS_BASISLZ`.

The supercompression global data contains compressed codebooks. See the [ETC1S spec](https://github.com/BinomialLLC/basis_universal/wiki/.basis-File-Format-and-ETC1S-Texture-Video-Specification) for details on the format.

## 2. UASTC LDR 4x4

The `vk_format` field must be `KTX2_UNDEFINED`, and the DFD color model must be:

`
uint32_t KTX2_KDF_DF_MODEL_UASTC_LDR_4X4 = 166; // 0xA6
`

The block dimension fields in the DFD must be set to 4x4.

UASTC LDR 4x4 textures may have an alpha channel. Here's the [UASTC LDR 4x4 spec](https://github.com/BinomialLLC/basis_universal/wiki/UASTC-LDR-4x4-Texture-Specification). Internally UASTC LDR 4x4 uses a conservative union of both the ASTC LDR 4x4 and BC7 latents, but the block packing is simplified to free up space for hint values to accelerate transcoding to other formats. 

UASTC LDR 4x4 data may be supercompressed with Zstd.

UASTC LDR 4x4 has no supercompressed global data.

## 3. UASTC HDR 4x4

The `vk_format` field must be `KTX2_FORMAT_ASTC_4x4_SFLOAT_BLOCK` (see above), and the DFD color model must be:

`
uint32_t KTX2_KDF_DF_MODEL_UASTC_HDR_4X4 = 167; // 0xA7
`

The block dimension fields in the DFD must be set to 4x4.

UASTC HDR 4x4 data is 100% standard ASTC HDR 4x4 data, but constrained for fast transcoding to BC6H (unsigned variant only - ASTC HDR is unsigned). The [UASTC HDR 4x4 spec](https://github.com/BinomialLLC/basis_universal/wiki/UASTC-HDR-4x4-Texture-Specification) describes the exact configurations supported. The texture data is standard ASTC HDR, but it cannot utilize configurations that are not supported by the UASTC HDR 4x4 spec, otherwise fast latent to latent transcoding from ASTC HDR to BC6H wouldn't be practical.

UASTC HDR 4x4 textures do not support alpha channels. ASTC HDR 4x4 does, but the constrained subset of ASTC HDR we support to enable fast, simple transcoding to BC6H does not. (BC6H doesn't support alpha.)

UASTC HDR 4x4 data may be supercompressed with Zstd.

UASTC HDR 4x4 has no supercompressed global data.

The DFD color model is what makes a file UASTC HDR 4x4: a file with color model 167 always takes the UASTC HDR 4x4 path (`basis_tex_format::cUASTC_HDR_4x4`, with its direct UASTC HDR 4x4 to BC6H transcoder), never the general ASTC HDR 4x4 path. The same vkFormat with the plain ASTC color model (162) is a [standard ASTC HDR 4x4 file](#standard-astc-hdr-4x4-ktx2-files-read-only) (`basis_tex_format::cASTC_HDR_4x4`), which may use any ASTC 4x4 block.

## 4. ASTC HDR 6x6

The `vk_format` field must be `KTX2_FORMAT_ASTC_6x6_SFLOAT_BLOCK` (see above), and the DFD color model must be:

`
uint32_t KTX2_KDF_DF_MODEL_ASTC = 162; // 0xA2
`

The block dimension fields in the DFD must be set to 6x6.

The transcoder uses a fully compliant ASTC HDR decoder whenever it has to decode this format to plain texels. If the ASTC HDR 6x6 block data has alpha, it will be decoded correctly but the alpha data may be ignored depending on the output transcode format. (BC6H doesn't support alpha.)

ASTC HDR 6x6 data may be supercompressed with Zstd. 

ASTC HDR 6x6 has no supercompressed global data.

## 5. UASTC HDR 6x6i (intermediate)

The `vk_format` field must be `KTX2_UNDEFINED`, and the DFD color model must be:

`
uint32_t KTX2_KDF_DF_MODEL_UASTC_HDR_6X6_INTERMEDIATE = 168; // 0xA8
`

The supercompression type must be `KTX2_SS_UASTC_HDR_6x6I` (4). (Files written by basisu v1.6 and v2.0 used `KTX2_SS_BASISLZ` (1) instead; the transcoder still reads them.)

The supercompressed global data contains a seek table: an array of `ktx2_slice_offset_len_desc_std` struct's, one per KTX2 "image" (the image count = `max(header.layer_count, 1) * header.face_count * header.m_level_count`):

```
struct ktx2_slice_offset_len_desc_std
{
    uint32_t m_slice_byte_offset; // mipmap relative offset (NOT the absolute file offset)
    uint32_t m_slice_byte_length; // byte length of this image's data
    uint32_t m_profile; // codec-specific profile/version word; interpretation depends on the format (see below)
};
```

Here's how to compute the index to use within this array, given the mipmap `level_index`, the array `layer_index`, and the cubemap `face_index`:

```
const uint32_t image_index =
	(level_index * basisu::maximum<uint32_t>(m_header.m_layer_count, 1) * m_header.m_face_count) +
	layer_index * m_header.m_face_count +
	face_index;
```

**The `m_profile` field.** This 32-bit little-endian word is codec-specific: each of the three formats that share this seek table (UASTC HDR 6x6i, [XUASTC LDR](#7-xuastc-ldr-4x4-12x12), and [XUBC7](#8-xubc7)) packs it differently. For **UASTC HDR 6x6i**, the low 16 bits hold the stream's 16-bit signature/version marker — a copy of the first two bytes of the mipmap level's data — and the high 16 bits are 0:

```
uint32_t UASTC_6x6_HDR_SIG0 = 0xABCD; // original v1.6 stream format
uint32_t UASTC_6x6_HDR_SIG1 = 0xABCE; // v2.0 stream format (2x2->4x4 weight grid upsampling change;
                                      // NOT backwards compatible with older decoders)
```

So `m_profile` is `0x0000ABCD` for a v1.6-format stream or `0x0000ABCE` for a v2.0-format stream. The encoder writes v1.6-format streams by default (`basisu -hdr_6x6i_16_compatibility`, readable by v1.6+ transcoders); `-hdr_6x6i_20_compatibility` writes v2.0-format streams (slightly lower bitrate, v2.0+ transcoders only). (KTX-Software surfaces this same field as `rgbSliceType`, printed as `0xabcd` / `0xabce` — see the `ktx info` dump near the bottom of this page.) The transcoder currently reads only `m_slice_byte_offset` and `m_slice_byte_length` and **ignores `m_profile`**; the signature/version is re-read from the slice payload at decode time. The field is written for forward compatibility and for external introspection tools.

The block dimension fields in the DFD must be set to 6x6.

UASTC HDR 6x6i doesn't support alpha channels. Here's the [UASTC HDR 6x6i spec](https://github.com/BinomialLLC/basis_universal/wiki/UASTC-HDR-6x6-Intermediate-File-Format-(Basis-GPU-Photo-6x6)).

Note: UASTC HDR 6x6i is the "Codec". Each mipmap level has a small header or marker which defines the exact "version" (or variant, or semantic contract) used by that mipmap level. Each mipmap level may in theory use a different version. In practice, they'll very likely all use the same version. The version field allows Binomial to signal to the transcoder exactly which semantics should be used during transcoding. Binomial will always keep transcoder compatibility with all versions whenever possible. Currently there are 2 stream versions (those written by v1.6, and later by v2.0).

## 6. ASTC LDR 4x4-12x12
ASTC LDR data may be supercompressed with Zstd.

The `vk_format` field in the header must be between [`KTX2_FORMAT_ASTC_4x4_UNORM_BLOCK`, `KTX2_FORMAT_ASTC_12x12_SRGB_BLOCK`] (this range includes the linear and sRGB variants). During compression when computing candidate distortions, our encoder will configure its ASTC decoder to be compatible with this `vk_format` (sRGB or linear).

The DFD's model color field must be:

```
uint32_t KTX2_KDF_DF_MODEL_ASTC = 162; // 0xA2
```

The block dimension fields in the DFD must be set correctly and match the `vk_format` field. 

The UNORM `vk_format`'s will be emitted if the encoder was in linear mode, otherwise sRGB. This field slightly modifies how ASTC LDR blocks will be decoded by the transcoder (see the ASTC LDR specification).

The transcoder uses a fully compliant ASTC LDR decoder whenever it has to decode these formats.

ASTC LDR 4x4-12x12 may have an alpha channel. Our encoder signals it with a non-standard DFD channelId, which `ktx validate` rejects (see [DFD - Alpha Channel Determination](#dfd---alpha-channel-determination)).

ASTC LDR 4x4-12x12 data may be supercompressed with Zstd.

ASTC LDR 4x4-12x12 has no supercompressed global data.

## 7. XUASTC LDR 4x4-12x12

The `vk_format` field must be `KTX2_UNDEFINED`, and the DFD color model must be:

`
uint32_t KTX2_KDF_DF_MODEL_XUASTC_LDR_INTERMEDIATE = 169; // 0xA9
`

The standard ASTC/XUASTC block dimensions are written into the DFD, with `bytesPlane0 = 16` (legacy v2.0 files wrote `0`). Writers emit a 44-byte (1-sample) basic DFD; decoders also accept 60-byte (2-sample) basic DFDs for XUASTC LDR, validating the header and sample 0 identically and ignoring sample 1. The DFD's `transferFunction` and alpha `channelId` are per-file advisory hints — decoding uses each level's System Header (`sRGB` and `has_alpha`).

The supercompression type must be `KTX2_SS_XUASTC_LDR` (5). (Files written by basisu v2.0 used `KTX2_SS_BASISLZ` (1) with an older 8-byte seek table entry; the transcoder still reads them. See [XUASTC LDR - Container and KTX2](XUASTC-LDR-Container-and-KTX2#the-seek-table-supercompression-global-data).)

The supercompression global data contains the same format seek tables as [UASTC HDR 6x6i](#5-uastc-hdr-6x6i-intermediate) — see the `ktx2_slice_offset_len_desc_std` struct and the `image_index` formula in that section.

**The `m_profile` field for XUASTC LDR.** XUASTC LDR packs the shared 32-bit little-endian `m_profile` word as:

```
bits  0..7  : entropy profile index = the first byte of the slice's payload
              (the xuastc_ldr_syntax value chosen for this mipmap level):
                  0 = cFullArith       (full arithmetic coding)
                  1 = cHybridArithZStd (hybrid arithmetic + Zstd)
                  2 = cFullZStd        (full Zstd)
                  3 = striped and/or model-primed full arithmetic container (new in v3.0)
                  4 = striped and/or model-primed hybrid container (new in v3.0)
                  5 = striped full Zstd container (new in v3.0)
bits  8..15 : XUASTC LDR codec variant index ("version"), currently hardcoded to 0x01
              (there is only one variant today)
bits 16..31 : reserved (0)
```

i.e. the encoder computes `m_profile = payload_byte0 | (0x01 << 8)`. See the `xuastc_ldr_syntax` profile enum in the [XUASTC LDR specification](XUASTC-LDR-Specification#xuastc-ldr-profiles-syntaxes), and [XUASTC LDR - Stripes and Model Priming](XUASTC-LDR-Stripes#ktx2-m_profile-values) for the containers (3, 4, 5). Each mipmap level may use a different entropy profile (see below). As with the other formats sharing this seek table, the transcoder ignores `m_profile` and re-derives the entropy profile from the payload's first byte at decode time.

XUASTC LDR 4x4-12x12 may have an alpha channel.

Each mipmap level may use a different entropy profile. The encoder's default behavior is to always use the arithmetic profile on mipmap levels containing `DISABLE_FASTER_FORMAT_TOTAL_BLOCKS_THRESH` (64) total blocks or less. The Zstd profile's header overhead is too high for the smallest mipmap levels. The arithmetic profile is slower to transcode, but has very little header overhead. This behavior will likely be changing (and become more configurable) in future versions of the library.

Khronos standardization efforts for XUASTC LDR are ongoing. We have aligned the global supercompression seek tables used by XUASTC LDR to be the same as UASTC HDR 6x6i's to assist standardization. The `DeblockFilterID` key tells a transcoder or renderer whether the content was encoded for deblocking: see [Deblocking Filter ID](#deblocking-filter-id).

XUASTC LDR files written with default settings by v3.0 can need a v3.0+ transcoder: large levels are split into stripes, and arithmetic and hybrid profile levels use model priming (seek table `m_profile` low byte 3, 4 or 5). See [XUASTC LDR - Stripes and Model Priming](XUASTC-LDR-Stripes#compatibility) for how to write files older transcoders can read.

Note: XUASTC LDR is the "Codec". Each mipmap level has a small header which defines the exact XUASTC LDR entropy "profile" (arithmetic, hybrid, or full Zstd), and the "version" (or variant, or semantic contract) used by that mipmap level. Each mipmap level may use a different profile, and (in theory) a different version. (In practice, they'll very likely all use the same profile version.) The version field allows Binomial to signal to the transcoder exactly which semantics should be used during transcoding. Binomial will always keep transcoder compatibility with all versions whenever possible. Currently there is only a single version of XUASTC LDR for all profiles.

## 8. XUBC7

XUBC7 was released in basisu v2.50 (on 7/1/2026). It is supercompressed standard (i.e. full-featured) BC7: the transcoder decodes each block back to a standard BC7 block, and it transcodes near-losslessly to ASTC LDR 4x4, or to the other LDR GPU texture formats we support such as ETC1/2 etc. XUBC7 is an LDR-only format. XUBC7 supports the entire BC7 texture format: all modes, all mode features, single or dual plane, 2/3 subsets, and all possible partition patterns.

The `vk_format` field must be `KTX2_UNDEFINED`, and the DFD color model must be:

```
const uint32_t KTX2_KDF_DF_MODEL_XUBC7 = 170; // 0xAA, TODO - coordinate with Khronos on this
```

The supercompression type must be `KTX2_SS_XUBC7` (6).

As this format is supercompressed standard BC7, the block dimensions are always 4x4. The encoder hardcodes the DFD's texel block dimension fields to 4x4, and the transcoder ignores them for XUBC7 and always uses 4x4.

### Alpha

XUBC7 may have an alpha channel. As with UASTC LDR 4x4, ASTC LDR 4x4-12x12, and XUASTC LDR 4x4-12x12, alpha presence is signaled in the DFD's `channelType` field (see [DFD - Alpha Channel Determination](#dfd---alpha-channel-determination)): the encoder writes `KTX2_DF_CHANNEL_UASTC_RGBA` (3) if any source image has alpha, otherwise `KTX2_DF_CHANNEL_UASTC_RGB` (0), and the transcoder reads this field to set its `has_alpha` flag. The DFD `channelType` value is provided for external callers and introspection tools; the authoritative alpha flag lives **per slice** — each (level, layer, face) image carries its own alpha flag inside its own payload.

Additionally, the first byte of each slice's payload is a format-dispatch marker that (for the smallest or "tiny" mipmap levels) also carries the alpha bit:

- `0xB7` — a regular blob-container slice. Alpha is taken from the slice's `xbc7_header.m_flags` field, where bit 0 is `XBC7_FLAG_HAS_ALPHA` (1). The decoder rejects any other flag bits as unknown (`if (hdr.m_flags & ~XBC7_FLAG_HAS_ALPHA) return false;`).
- `0xB8` / `0xB9` — a "tiny mip" slice: the smallest mip levels are stored as a short marker followed by 16 raw BC7 bytes per block, with no header flags byte. Here the alpha bit rides in the marker itself: `0xB8` = no alpha, `0xB9` = has alpha.

This first payload byte is exactly what the seek table's `m_profile` low 8 bits record (see below).

### Transfer function (sRGB vs. linear)

As an LDR format, the DFD's transfer function field will be either `KTX2_KHR_DF_TRANSFER_SRGB` (2) or `KTX2_KHR_DF_TRANSFER_LINEAR` (1), depending on the encoder's decode profile. See [DFD - Linear vs. sRGB Determination](#dfd---linear-vs-srgb-determination).

### Supercompression global data (seek table)

XUBC7 stores a seek table in the KTX2 `supercompressionGlobalData` block, using the same `ktx2_slice_offset_len_desc_std` layout as [UASTC HDR 6x6i](#5-uastc-hdr-6x6i-intermediate) and [XUASTC LDR](#7-xuastc-ldr-4x4-12x12). The transcoder needs it to locate the variable-length compressed slice for each image. It is an array with one 12-byte descriptor per KTX2 "image", where:

```
image_count = max(header.layer_count, 1) * header.face_count * header.level_count
```

The array is indexed with the same `image_index` formula given in the [UASTC HDR 6x6i section](#5-uastc-hdr-6x6i-intermediate):

```
image_index =
    (level_index * max(header.layer_count, 1) * header.face_count) +
    (layer_index * header.face_count) +
    face_index;
```

Each descriptor is (all fields little-endian):

```
struct ktx2_slice_offset_len_desc_std   // 12 bytes
{
    uint32_t m_slice_byte_offset; // offset of this image's compressed data, RELATIVE to the start of the
                                  // KTX2 mipmap level's data (NOT the absolute file offset)
    uint32_t m_slice_byte_length; // compressed byte length of this image's XUBC7 slice
    uint32_t m_profile;           // codec-specific profile/version word (see below)
};
```

To get the absolute file offset of an image's compressed data for image *(level L, layer, face)*:

```
absolute_offset = levelIndex[L].byteOffset + seek_table[image_index].m_slice_byte_offset
```

Here `levelIndex[]` is the standard KTX2 *level index* array (see the [KTX2 specification](https://registry.khronos.org/KTX/specs/2.0/ktxspec.v2.html)). It's stored immediately after the KTX2 header, and holds one 24-byte entry per mipmap level:

```
struct levelIndexEntry   // 24 bytes, one per mipmap level
{
    uint64_t byteOffset;             // absolute file offset of this level's data
    uint64_t byteLength;             // total byte length of this level's data
    uint64_t uncompressedByteLength; // 0 for XUBC7
};
```

All fields are little-endian. The array is ordered largest mip first, so `levelIndex[0]` is the base (full-resolution) level. Note that the level *data* itself is physically stored in the file smallest mip first, so `byteOffset` values decrease as the array index increases. For concrete examples, see the `LevelN.byteOffset` values in the `ktx info` dumps near the end of this page.

**The `m_profile` word for XUBC7.** The encoder packs two 8-bit fields into the low 16 bits; the high 16 bits are reserved and written as 0:

```
bits  0..7  : slice marker / profile-version byte -- a verbatim copy of the FIRST byte of this slice's
              compressed payload:
                  0xB7 = regular blob-container slice (alpha comes from xbc7_header.m_flags)
                  0xB8 = tiny-mip slice, no alpha
                  0xB9 = tiny-mip slice, has alpha
bits  8..15 : XUBC7 codec variant index ("version"), currently hardcoded to 0x01
              (there is only one variant today; this exists so future stream
               revisions can be signaled without a container change)
bits 16..31 : reserved (0)
```

i.e. the encoder computes `m_profile = payload_byte0 | (0x01 << 8)`. Because the low byte is copied straight from the first payload byte, it doubles as a per-mip marker/alpha indicator (see [Alpha](#alpha) above): a descriptor whose low byte is `0xB9` is a tiny mip with alpha, `0xB8` a tiny mip without alpha, and `0xB7` a regular slice whose alpha is stored in its `xbc7_header.m_flags`.

For comparison, the other two formats that share this struct pack `m_profile` differently:

| Format | `m_profile` low 16 bits |
|---|---|
| **XUBC7** | `payload_byte0` (marker 0xB7/0xB8/0xB9) in bits 0-7, codec variant `0x01` in bits 8-15 |
| **XUASTC LDR** | syntax byte (`0`–`2` legacy arithmetic / hybrid / Zstd, or `3`–`5` striped/primed containers) in bits 0-7, codec variant `0x01` in bits 8-15 |
| **UASTC HDR 6x6i** | full little-endian 16-bit marker = `payload_byte0 \| (payload_byte1 << 8)` |

**Transcoder behavior.** The transcoder reads only `m_slice_byte_offset` and `m_slice_byte_length` from each descriptor and currently **ignores `m_profile`** entirely; every profile / variant / alpha decision for XUBC7 is re-derived from the slice payload itself at decode time. `m_profile` is written for forward compatibility and for external introspection tools (so a tool can report a slice's marker and codec variant without having to decode the payload).

### Entropy coding / Zstd

At the KTX2 container level the supercompression scheme is `KTX2_SS_XUBC7` (6), *not* `KTX2_SS_ZSTANDARD` (2). The mipmap level data is therefore NOT Zstd-decompressed as a single unit (unlike UASTC LDR 4x4). Instead, each XUBC7 slice is a self-describing container whose internal sub-blocks ("blobs") are individually Zstd-compressed, or stored raw when Zstd wouldn't shrink them (see the payload structure below). As a consequence, the per-level `uncompressedByteLength` in the level index is always 0 for XUBC7, and no mipPadding bytes are written.

### Slice payload structure

Each addressed slice (one KTX2 "image", located via the seek table above) is one of three payload forms, distinguished by its first byte — which is also the byte copied into the seek table's `m_profile` low 8 bits:

**1. Blob-container slice (marker `0xB7`)** — the normal form. It is a tagged "blob stream": a small directory of independently-stored byte blobs, each either Zstd-compressed or stored raw (whichever is smaller — so noisy streams such as AC sign bits automatically stay raw). Serialized layout (little-endian; sizes are LEB128 varints, 7 bits/byte, high bit = continue):

```
[uint8  0xB7]              begin marker (BLOB_STREAM_MAGIC_BEGIN)
[uint8  num_blobs]         only non-empty blobs are stored
repeated num_blobs times:
    [uint8 id_and_flag]    low 7 bits = blob id (< 128); high bit: 1 = Zstd-compressed, 0 = stored raw
    if raw:        [varint size]                                  // size > 0; 'size' bytes follow
    if compressed: [varint uncompressed_size][varint stored_size] // both > 0, stored_size < uncompressed_size
    [blob data]
[uint8  0x6A]              end marker (BLOB_STREAM_MAGIC_END); must land exactly on the final byte
```

The header blob (blob id `cBlobHeader = 0`) is a 7-byte `xbc7_header`:

```
#pragma pack(push, 1)
struct xbc7_header
{
    uint16_t m_width_in_texels;   // LE, exact image width  (1..16384)
    uint16_t m_height_in_texels;  // LE, exact image height (1..16384)
    uint8_t  m_dct_q;             // global DCT quantizer, 1..100
    uint8_t  m_flags;             // bit 0 = XBC7_FLAG_HAS_ALPHA (1); any other bit set => rejected as unknown
    uint8_t  m_num_stripes;       // encoder stripe count (>= 1)
};
#pragma pack(pop)
```

The remaining blobs carry the per-block command / config / partition / endpoint / weight streams that reconstruct each BC7 block. Those are internal to the XUBC7 codec and outside the scope of this container document — see the [XUBC7 File Format](https://github.com/BinomialLLC/basis_universal/wiki/XUBC7-File-Format) page for a high-level description of the full slice structure and blob catalog.

**2 & 3. Tiny-mip slice (markers `0xB8` / `0xB9`)** — the smallest mip levels, where the blob-container overhead isn't worthwhile, are stored uncompressed with the alpha bit carried in the marker:

```
[uint8 marker]             0xB8 = no alpha, 0xB9 = has alpha
[uint8 num_blocks_x]       (> 0)
[uint8 num_blocks_y]       (> 0)
[16 bytes per block]       standard packed BC7 blocks, raster order (exactly num_blocks_x*num_blocks_y*16 bytes)
```

A tiny-mip slice stores no exact texel dimensions and no DCT quantizer; its logical size is block-aligned (`num_blocks_x*4` by `num_blocks_y*4`), and the whole payload length is validated to be exactly `3 + num_blocks_x*num_blocks_y*16` bytes.

---

# Standard BC1-5/BC7/BC6H KTX2 Files (read-only)

The transcoder reads standard (non-Basis) .KTX2 files holding BC1-BC5 or BC7 LDR block data, or BC6H UFLOAT HDR block data, as written by tools such as Khronos KTX-Software. `ktx2_transcoder::get_basis_tex_format()` reports them as `basis_tex_format::cBC1` to `cBC5`, `cBC7` and `cBC6H` (values 34-40; the C API's `BTF_BC1` to `BTF_BC7` and `BTF_BC6H`). `cBC6H` is the one HDR value (`is_hdr()` is true). These values only describe KTX2 files the transcoder reads: they are never valid in a .basis file, and the encoder can't produce them (`basis_compress()`, `bu_compress_texture()` and `basis_compressor_params::set_format_mode()` reject them).

| `vk_format` | Value | `basis_tex_format` | DFD (color model, samples) | Alpha |
|---|---|---|---|---|
| `BC1_RGB_UNORM` / `_SRGB` | 131 / 132 | `cBC1` | BC1A (128), 1 sample: COLOR (0) | no: index 3 of a 3-color block is opaque black |
| `BC1_RGBA_UNORM` / `_SRGB` | 133 / 134 | `cBC1` | BC1A (128), 1 sample: ALPHA (1) | yes: punch-through, index 3 is transparent black |
| `BC2_UNORM` / `_SRGB` | 135 / 136 | `cBC2` | BC2 (129), 2 samples: ALPHA (15), COLOR (0) | yes |
| `BC3_UNORM` / `_SRGB` | 137 / 138 | `cBC3` | BC3 (130), 2 samples: ALPHA (15), COLOR (0) | yes |
| `BC4_UNORM` | 139 | `cBC4` | BC4 (131), 1 sample | no |
| `BC5_UNORM` | 141 | `cBC5` | BC5 (132), 2 samples: RED (0), GREEN (1) | no |
| `BC7_UNORM` / `_SRGB` | 145 / 146 | `cBC7` | BC7 (134), 1 sample | yes (reported conservatively) |
| `BC6H_UFLOAT` | 143 | `cBC6H` (HDR) | BC6H (133), 1 sample: COLOR (0), 128 bits, qualifiers exactly FLOAT (unsigned) | no |

**Container rules.** Supercompression must be none (0) or Zstandard (2) (Zstd only when the transcoder was compiled with it); there's no supercompression global data. The DFD must agree with the `vk_format`: color model, transfer function (SRGB for the `_SRGB` formats, LINEAR otherwise), 4x4 texel blocks, bytesPlane0 (8 for BC1/BC4, 16 otherwise), the sample count and the channel ids. For BC6H the sample must also be an unsigned float covering the whole block (a SIGNED, EXPONENT or LINEAR qualifier, or a bitLength other than 127, rejects it). A file that disagrees is rejected by `init()`. Every size works: dimensions that aren't multiples of 4, mipmaps down to 1x1, non-square and tiny (<= 4x4) images, texture arrays, cubemaps and cubemap arrays. Not supported (rejected by `init()`): BC4/BC5 SNORM and BC6H SFLOAT (signed, vkFormat 144).

**Targets.** Exactly the [DDS transcoder](https://github.com/BinomialLLC/basis_universal/wiki/DDS-Transcoder)'s for the same BC data: BC1, BC3, BC4, BC5, BC7, ETC1, ETC2 RGB/RGBA, EAC R11/RG11, ASTC LDR 4x4, PVRTC1 4bpp RGB/RGBA (power of 2 dimensions only), RGBA32, RGB565, BGR565 and RGBA4444 for the LDR formats; BC6H, ASTC HDR 4x4, RGB_HALF, RGBA_HALF (alpha 1.0) and RGB_9E5 for BC6H (HDR and LDR don't mix, and there's no ASTC HDR 6x6 target: the transcoder has no real-time texel to ASTC HDR 6x6 encoder). A target that matches the source format (BC1, BC3, BC4, BC5, BC7) is a straight copy of the blocks; everything else is decoded and re-encoded with the transcoder's real-time encoders, so the output is byte-identical to transcoding the same blocks from a .DDS file. Details:
- BC2 has no BC2 target: it's always decoded (explicit 4-bit alpha, color in 4-color mode) and re-encoded, even to BC3.
- A BC7 block in the reserved mode (first byte 0) decodes as transparent black; a reserved-mode BC6H block decodes to 0.
- BC6H to ASTC HDR 4x4 clamps each texel to 65216.0, the largest value ASTC HDR encodes (unsigned BC6H decodes up to 65504.0), then re-encodes with the real-time ASTC HDR 4x4 encoder. RGB_9E5 is `pack_rgb9e5()` of the decoded half floats (values above 65408 clamp). The half float targets are the exact decoded values.
- PVRTC1 RGBA from a format without alpha (BC1_RGB, BC4, BC5) is encoded as PVRTC1 RGB, like the other KTX2 formats.
- The `channel0`/`channel1` parameters work as in the DDS transcoder: -1 = auto (the default) selects R for BC4/EAC R11 and R,G for BC5/EAC RG11; 0-3 override, except for a same-format copy (BC4 to BC4, BC5 to BC5), which is not re-encoded and ignores the channels.

**Output buffers** follow the other KTX2 formats: the output can't be cropped (a destination smaller than the image is a caller error), row pitches wider than the image are allowed, and PVRTC1 needs a pitch of 0 or the level's blocks per row.

**API.** `ktx2_transcoder::is_bc()`, `get_vk_format()` and `is_transcode_format_supported(fmt)` (the per-file check — which applies to **all** LDR KTX2 formats, enforcing PVRTC1's power-of-2 rule across every LDR format [4×4 block grid for ETC1S/UASTC LDR 4x4, level-0 pixel dimensions for XUASTC/ASTC/XUBC7/BC], rejecting Zstd-supercompressed files and full-Zstd XUASTC LDR slices when `BASISD_SUPPORT_KTX2_ZSTD=0`, and asserting via `BASIST_ASSERT_CALLER_ERROR()` if called before `init()`); `basis_is_format_supported(fmt, cBC1..cBC6H)` gives the same target list without the file. `start_transcoding()` must be called first, as for the other formats. The C API has `bt_ktx2_is_bc()`, `bt_ktx2_get_vk_format()` and `bt_ktx2_is_transcode_format_supported()`; Python `Transcoder.is_bc()`, `get_vk_format()` and the `KTX2Info` fields `is_bc` and `vk_format`; WebGL `KTX2File.isBC()`, `getVkFormat()` and `isTranscodeFormatSupported()`. The `basisu` tool's `-info`, `-validate`, `-unpack`, `-export_dds` and `-export_ktx` modes work on these files like on any other .KTX2 file.

The implementation lives in `transcoder/basisu_ktx2_bc_transcoder.inl`. It reuses the DDS transcoder's BC block decoders and target table without modifying the DDS transcoder.


# Standard ASTC HDR 4x4 KTX2 Files (read-only)

The transcoder reads standard ASTC HDR 4x4 .KTX2 files: any valid ASTC 4x4 block data, not just the UASTC HDR 4x4 subset our encoder writes. Such files come from ARM's astcenc (`-ch`/`-cH`; strip the .astc file's 16-byte header, then wrap the raw blocks with `ktx create --raw --format ASTC_4x4_SFLOAT_BLOCK --width W --height H [--zstd N]`, one raw file per level/layer/face), PVRTexTool, or [basisu_pack](https://github.com/BinomialLLC/basis_universal/wiki/basisu_pack-Command-Line-Tool) (`-format ASTC_HDR_4x4`). `ktx2_transcoder::get_basis_tex_format()` reports them as `basis_tex_format::cASTC_HDR_4x4` (value 41; the C API's `BTF_ASTC_HDR_4X4`, Python's `BasisTexFormat.cASTC_HDR_4x4`, WebGL's `basis_tex_format.cASTC_HDR_4x4`). Like `cBC1`-`cBC6H`, this value only describes KTX2 files the transcoder reads: it's never valid in a .basis file, and the encoder can't produce it (basisu's own ASTC HDR 4x4 output is UASTC HDR 4x4, `cUASTC_HDR_4x4`). `is_hdr()` and `is_hdr_4x4()` are true, `is_hdr_6x6()` is false, and the block size is 4x4.

**Header requirements** (anything else is rejected by `init()`):
- `vk_format` is `VK_FORMAT_ASTC_4x4_SFLOAT_BLOCK` (1000066000). vkFormat `UNDEFINED` isn't accepted on this path.
- The DFD color model is ASTC (162). Color model 167 is UASTC HDR 4x4: those files always take the [UASTC HDR 4x4](#3-uastc-hdr-4x4) path, unchanged.
- A single sample DFD (44 bytes) with texel block dimensions 4x4x1.
- Supercompression none (0) or Zstandard (2), and no supercompression global data. ZLIB, BasisLZ and our own schemes are rejected.
- The DFD's `sampleLower`/`sampleUpper` aren't read (the standard values are -1.0/1.0; a file with other values is still accepted). The transfer function and primaries get the same generic check as every other format.
- 2D textures, mipmaps, texture arrays, cubemaps and cubemap arrays, any size (dimensions that aren't multiples of 4 included). 3D textures are rejected, as for every format.
- `get_has_alpha()` is false (our HDR formats have no alpha); RGBA_HALF still writes the decoded alpha.

**Targets:** exactly UASTC HDR 4x4's: ASTC HDR 4x4, BC6H, RGBA_HALF, RGB_HALF and RGB_9E5. There are no LDR targets (as for every HDR format) and no ASTC HDR 6x6 target.
- **ASTC HDR 4x4** is a straight copy of the blocks (never validated).
- **RGBA_HALF, RGB_HALF and RGB_9E5** are decoded with the transcoder's ASTC decoder (`astc_helpers`), the same code UASTC HDR 4x4 uses for these targets, so a model 162 file and a model 167 file with the same blocks give byte-identical output. The half float targets are the exact decoded values (`decode_block(cDecodeModeHDR16)`); RGB_9E5 is decoded directly to shared-exponent 9E5 (`decode_block(cDecodeModeRGB9E5)`): HDR-endpoint texels are packed from their half values (`pack_rgb9e5_hdr_astc()`), LDR-endpoint texels from their exact UNORM16 values (`pack_rgb9e5_ldr_astc()`) rather than via half floats.
- **BC6H** (unsigned, `BC6H_UF16`): each block is decoded to half floats and re-encoded with the real-time BC6H encoder (bc6hf), the same encoder as ASTC HDR 6x6 to BC6H. Each 4x4 ASTC block gives one BC6H block (edge blocks encode the block's full decode, padding texels included). `cDecodeFlagsHighQuality` changes the output for this format: the encoder also tries 2-subset patterns (there's no guarantee the result is better on every image). That's as for ASTC HDR 6x6, and unlike UASTC HDR 4x4, whose direct transcode ignores the flag.
- **LDR blocks** (LDR endpoint modes and LDR void extents are legal in the ASTC HDR profile) decode normally, to values in [0,1].
- **Negative void extents:** BC6H unsigned can't hold negative values, so an HDR void extent color whose RGB has a sign bit set (a negative value, or -0.0) is clamped to +0 for BC6H; it isn't rejected. The half float targets keep the stored bits and RGB_9E5 clamps negatives to 0. (ASTC HDR 6x6 and UASTC HDR 4x4 to BC6H still fail such blocks; real encoders don't write them: astcenc 5.7.1 writes +0 for -0.0 and negative inputs.)
- **Invalid blocks:** a reserved or illegal block encoding, or a NaN/Inf HDR void extent, fails every decoded target (the transcode returns false; no assert), while the copy succeeds.

**Threading** uses the usual opt-in mechanism (`cDecodeFlagsAllowJobPool` plus the global job pool): BC6H, RGB_9E5, RGBA_HALF and RGB_HALF are split into bands of whole source block rows, each at least UASTC HDR 4x4's `BASISU_UASTC_HDR_4X4_MIN_BLOCKS_PER_BAND` (2048 blocks); a level needs at least 2 bands (about 4096 blocks, e.g. 256x256 texels) to thread. Smaller levels, the copy, and transcodes without a pool run serially. The output is byte-identical either way.

**API.** Nothing new beyond the format value: call `start_transcoding()` first as for every format (it isn't currently required for this format, but other formats require it and this one may in the future), `is_transcode_format_supported()` and `basis_is_format_supported(fmt, cASTC_HDR_4x4)` list the five targets, and the low-level class is `basisu_lowlevel_astc_hdr_4x4_transcoder`. The `basisu` tool's `-info`, `-validate`, `-unpack`, `-export_dds` and `-export_ktx` modes, `basisu_unpack`, the C API, Python, WebGL and KTX2 Studio all handle these files.

# Standard ASTC HDR 5x4-12x12 KTX2 Files (read-only)

The transcoder reads standard ASTC HDR .KTX2 files at the other 12 2D ASTC block sizes too: **5x4, 5x5, 6x5, 8x5, 8x6, 10x5, 10x6, 8x8, 10x8, 10x10, 12x10 and 12x12**. With [ASTC HDR 4x4](#standard-astc-hdr-4x4-ktx2-files-read-only) and [ASTC HDR 6x6](#4-astc-hdr-6x6), that's all 14 standard ASTC block sizes. Any valid ASTC block data of the file's size is accepted. Such files come from ARM's astcenc (`-ch`/`-cH` with the block size, e.g. `astcenc -cH in.exr out.astc 8x8 -medium`; strip the .astc file's 16-byte header, then wrap the raw blocks with `ktx create --raw --format ASTC_8x8_SFLOAT_BLOCK --width W --height H [--zstd N]`, one raw file per level/layer/face) or PVRTexTool (`-f ASTC_8x8,SF,lRGB`). basisu and basisu_pack don't write them (basisu_pack's ASTC HDR formats are 4x4 and 6x6).

Each size has its own KTX2-read-only `basis_tex_format` value and its own copy target. The values are permanent. Like `cBC1`-`cBC6H` and `cASTC_HDR_4x4`, the source values only describe KTX2 files the transcoder reads: they're never valid in a .basis file, and the encoder can't produce them. The order is the ASTC LDR order (by the number of texels per block), not the vkFormat order:

| Block size | vkFormat | `basis_tex_format` (C API `BTF_*`) | Copy target `transcoder_texture_format` (C API `BT_TF_*`) |
|---|---|---|---|
| 5x4 | `ASTC_5x4_SFLOAT_BLOCK` (1000066001) | `cASTC_HDR_5x4` = 42 (`BTF_ASTC_HDR_5X4`) | `cTFASTC_HDR_5x4_RGBA` = 42 (`BT_TF_ASTC_HDR_5X4_RGBA`) |
| 5x5 | `ASTC_5x5_SFLOAT_BLOCK` (1000066002) | `cASTC_HDR_5x5` = 43 | `cTFASTC_HDR_5x5_RGBA` = 43 |
| 6x5 | `ASTC_6x5_SFLOAT_BLOCK` (1000066003) | `cASTC_HDR_6x5` = 44 | `cTFASTC_HDR_6x5_RGBA` = 44 |
| 8x5 | `ASTC_8x5_SFLOAT_BLOCK` (1000066005) | `cASTC_HDR_8x5` = 45 | `cTFASTC_HDR_8x5_RGBA` = 45 |
| 8x6 | `ASTC_8x6_SFLOAT_BLOCK` (1000066006) | `cASTC_HDR_8x6` = 46 | `cTFASTC_HDR_8x6_RGBA` = 46 |
| 10x5 | `ASTC_10x5_SFLOAT_BLOCK` (1000066008) | `cASTC_HDR_10x5` = 47 | `cTFASTC_HDR_10x5_RGBA` = 47 |
| 10x6 | `ASTC_10x6_SFLOAT_BLOCK` (1000066009) | `cASTC_HDR_10x6` = 48 | `cTFASTC_HDR_10x6_RGBA` = 48 |
| 8x8 | `ASTC_8x8_SFLOAT_BLOCK` (1000066007) | `cASTC_HDR_8x8` = 49 | `cTFASTC_HDR_8x8_RGBA` = 49 |
| 10x8 | `ASTC_10x8_SFLOAT_BLOCK` (1000066010) | `cASTC_HDR_10x8` = 50 | `cTFASTC_HDR_10x8_RGBA` = 50 |
| 10x10 | `ASTC_10x10_SFLOAT_BLOCK` (1000066011) | `cASTC_HDR_10x10` = 51 | `cTFASTC_HDR_10x10_RGBA` = 51 |
| 12x10 | `ASTC_12x10_SFLOAT_BLOCK` (1000066012) | `cASTC_HDR_12x10` = 52 | `cTFASTC_HDR_12x10_RGBA` = 52 |
| 12x12 | `ASTC_12x12_SFLOAT_BLOCK` (1000066013) | `cASTC_HDR_12x12` = 53 | `cTFASTC_HDR_12x12_RGBA` = 53 |

`basis_tex_format::cTotalFormats` is 54 (`BTF_TOTAL_FORMATS`), and `transcoder_texture_format::cTFTotalTextureFormats` is 55 (`BT_TF_TOTAL_TEXTURE_FORMATS`, including `cTFBC2_RGBA = 54`). The same names are in Python (`BasisTexFormat.cASTC_HDR_5x4`, `TranscoderTextureFormat.TF_ASTC_HDR_5X4_RGBA`, ...) and WebGL (`basis_tex_format.cASTC_HDR_5x4`, `transcoder_texture_format.cTFASTC_HDR_5x4_RGBA`, ...). The source format names are `ASTC_HDR_5x4` ... `ASTC_HDR_12x12`. `basis_tex_format_is_std_astc_hdr()` is true for `cASTC_HDR_4x4` and these 12 (not for `cASTC_HDR_6x6`), and `basis_transcoder_format_is_astc_hdr()` for every ASTC HDR target (4x4, 6x6 and these 12).

For these files `is_hdr()` is true, while `is_hdr_4x4()` and `is_hdr_6x6()` are false: use `get_basis_tex_format()`, or `get_block_width()`/`get_block_height()`, to find the block size.

**Header requirements** (the same as [standard ASTC HDR 4x4](#standard-astc-hdr-4x4-ktx2-files-read-only)'s, at the file's block size; anything else is rejected by `init()`):
- `vk_format` is one of the 12 `ASTC_WxH_SFLOAT_BLOCK` values above. vkFormat `UNDEFINED` isn't accepted on this path.
- The DFD color model is ASTC (162). The UASTC HDR 4x4 color model (167) is only valid with the 4x4 vkFormat.
- A single sample DFD (44 bytes) with texel block dimensions W x H x 1, matching the vkFormat.
- Supercompression none (0) or Zstandard (2), and no supercompression global data.
- The DFD's `sampleLower`/`sampleUpper` aren't read, and the transfer function gets only the same generic check as every other format.
- 2D textures, mipmaps, texture arrays, cubemaps and cubemap arrays, any size (dimensions that aren't multiples of the block size included). 3D textures are rejected, as for every format.
- `get_has_alpha()` is false (our HDR formats have no alpha); the copy and RGBA_HALF still keep the decoded alpha.

**Targets:** the file's own block size's ASTC HDR target (a copy), BC6H, RGBA_HALF, RGB_HALF and RGB_9E5. Nothing else: no LDR targets (as for every HDR format), no other ASTC HDR block size, and no ASTC HDR 4x4 or 6x6 target (the transcoder has no W x H to 4x4 or 6x6 re-encode). `is_transcode_format_supported()` and `basis_is_format_supported(fmt, cASTC_HDR_WxH)` list these five.
- **The copy** (`cTFASTC_HDR_WxH_RGBA`) writes the blocks unchanged and is never validated.
- **RGBA_HALF, RGB_HALF and RGB_9E5** are decoded with the transcoder's ASTC decoder (`astc_helpers`), W x H texels per block. The half float targets keep every bit of the decode, sign bits included; RGB_9E5 packs a negative channel as 0. On our generated test files the half float output matches ARM astcenc 5.7.1's `-dh` decode.
- **BC6H** (unsigned, `BC6H_UF16`): the decoded texels are re-encoded with the real-time BC6H encoder (bc6hf), the same encoder as ASTC HDR 6x6 and standard ASTC HDR 4x4 to BC6H. Each source block is decoded once and each 4x4 BC6H block encoded once. `cDecodeFlagsHighQuality` changes the output (the encoder also tries 2-subset patterns), but there's no guarantee it's better for every image.
- **BC6H edges:** a 4x4 BC6H block can reach past the last decoded ASTC block (e.g. a 9 texel wide image is two 5x4 blocks, 10 texels, but three BC6H blocks, 12 texels). Such texels take the last decoded texel of that row or column, per axis, as for ASTC HDR 6x6. It only happens on an axis whose block dimension is 5, 6 or 10, never 4, 8 or 12.
- **LDR blocks** (LDR endpoint modes and LDR void extents are legal in the ASTC HDR profile) decode normally, to values in [0,1].
- **Negative void extents:** an HDR void extent color with a sign bit (a negative value, or -0.0) is clamped to +0 for BC6H, as for standard ASTC HDR 4x4.
- **Invalid blocks:** a reserved or illegal block encoding, a NaN/Inf HDR void extent, a weight grid larger than the block, or more than 64 weights fails every decoded target (the transcode returns false; no assert), while the copy succeeds. One invalid block fails the whole image. ([basisu_unpack](https://github.com/BinomialLLC/basis_universal/wiki/basisu_unpack-Command-Line-Tool#invalid-blocks) instead decodes such a texture block by block, with the bad blocks magenta.)
- **Deblocking:** none. HDR sources ignore `cDecodeFlagsNoDeblockFiltering`/`cDecodeFlagsForceDeblockFiltering` and the [`DeblockFilterID`](#deblocking-filter-id) key (no HDR format is deblocked, ASTC HDR 6x6 included).

**Threading** uses the usual opt-in mechanism (`cDecodeFlagsAllowJobPool` plus the global job pool): BC6H, RGB_9E5, RGBA_HALF and RGB_HALF are split into bands of whole source block rows. The band minimum depends on the block size, since the work per block grows with its texel count: blocks of fewer than 32 texels (5x4, 5x5, 6x5) use `BASISU_ASTC_HDR_WXH_SMALL_MIN_BLOCKS_PER_BAND` (256 source blocks), the other 9 sizes (8x5-12x12) `BASISU_ASTC_HDR_WXH_MIN_BLOCKS_PER_BAND` (128 source blocks). With these, every level of 64x64 or smaller is transcoded serially. For BC6H, each band is a multiple of 4/gcd(H,4) source block rows (H the block height: 1 row for heights 4, 8 and 12, 2 for 6 and 10, 4 for 5), so every band holds whole BC6H block rows. A level needs at least 2 bands to thread. Smaller levels (and every level of 64 or fewer blocks), the copy, and transcodes without a pool run serially. The output is byte-identical either way.

**API.** Call `start_transcoding()` first, as for every format (it isn't currently required for these files, but it may be in the future). The low-level class is `basisu_lowlevel_astc_hdr_transcoder`, one stateless class for all 12 sizes that takes the source `basis_tex_format` as a parameter (4x4, 6x6 and every other source format are caller errors there). The `basisu` tool's `-info`, `-validate`, `-unpack`, `-export_dds` (`BC6H`) and `-export_ktx` modes (`-export_ktx ASTC_HDR_5x4` ... `ASTC_HDR_12x12`: the copy, written to a KTX1 file with the `COMPRESSED_RGBA_ASTC_WxH_KHR` GL enum; or `BC6H`), `basisu_unpack`, the C API, Python (both backends), WebGL and KTX2 Studio all handle these files.

# DFD - Linear vs. sRGB Determination

For LDR formats, the DFD's transfer function field will be set to either LINEAR or sRGB, which indicates which ASTC LDR decoding profile was used during encoding. For HDR, it'll always be LINEAR (i.e. no transfer function).

```
uint32_t KTX2_KHR_DF_TRANSFER_LINEAR = 1;
uint32_t KTX2_KHR_DF_TRANSFER_SRGB = 2;
```

---

# DFD - REC 2020/BT2100 Color Gamut Determination

The C++ compressor API has numerous low-level settings (in `struct basis_compressor_params`) controlling compression and KTX2 file format generation. If the `m_astc_hdr_6x6_options.m_rec2020_bt2100_color_gamut` `bool` flag was set to true, the DFD's color primary field will be set to BT2020 (4). This is done even if the output format isn't ASTC HDR 6x6 or UASTC HDR 6x6i. (We'll be improving how this is handled in the future.)

This corresponds to the `cFlagREC2020` in the simplified C++ API `basis_compress()`, or the `BU_COMP_FLAGS_REC2020` compressor flag in the [C API](https://github.com/BinomialLLC/basis_universal/wiki/Pure-C-API-Common-Definitions).

```
enum ktx2_df_color_primaries
{
    KTX2_DF_PRIMARIES_UNSPECIFIED = 0,
    KTX2_DF_PRIMARIES_BT709 = 1,
    KTX2_DF_PRIMARIES_SRGB = 1,
    KTX2_DF_PRIMARIES_BT601_EBU = 2,
    KTX2_DF_PRIMARIES_BT601_SMPTE = 3,
    KTX2_DF_PRIMARIES_BT2020 = 4,
    KTX2_DF_PRIMARIES_CIEXYZ = 5,
    KTX2_DF_PRIMARIES_ACES = 6,
    KTX2_DF_PRIMARIES_ACESCC = 7,
    KTX2_DF_PRIMARIES_NTSC1953 = 8,
    KTX2_DF_PRIMARIES_PAL525 = 9,
    KTX2_DF_PRIMARIES_DISPLAYP3 = 10,
    KTX2_DF_PRIMARIES_ADOBERGB = 11
};
```

Important note about the REC 2020/BT2100 flag: The ASTC HDR 6x6 and UASTC HDR 6x6i's encoder uses different formulas to convert the input HDR linear RGB pixels to ICtCp/Delta E ITP space if the input is known to be REC 2020/BT 2100 vs. the default REC 709. It's important this flag is set correctly, otherwise the encoder will be internally computing distortions in the wrong color space.

---

# DFD - Alpha Channel Determination 

For ETC1S: The texture is assumed to have alpha if the DFD's length is 60 bytes (2 samples), otherwise it's assumed to be RGB only.

For UASTC LDR 4x4, ASTC LDR 4x4-12x12, XUASTC LDR 4x4-12x12, or XUBC7, the low 4 bits (`channelId`) of the DFD sample 0 `channelType` byte (at `uint32_t` offset 7 relative to the beginning of the DFD / initial `dfdTotalSize` field, bits 24–31 = 8-bit `channelType`, where bits 24–27 = 4-bit `channelId` and bits 28–31 = datatype qualifiers) are interpreted to determine if the texture has alpha:

```
uint32_t KTX2_DF_CHANNEL_UASTC_RGBA = 3U;
uint32_t KTX2_DF_CHANNEL_UASTC_RRRG = 5U;
```

If `channelId` is either of these values, it's assumed the texture has an alpha channel. See the [Khronos Data Format Specification v1.4.0](https://registry.khronos.org/DataFormat/specs/1.4/dataformat.1.4.pdf), "Section 5.6.14 KHR_DF_MODEL_UASTC" for the table of UASTC channel names.

**Standard ASTC LDR (DFD color model ASTC, 162) is a deliberate deviation.** The KTX 2.0 specification requires the ASTC sample's channelId to be `KHR_DF_CHANNEL_ASTC_DATA` (0): it has no standard way to say whether ASTC data has alpha. `basisu` and [basisu_pack](https://github.com/BinomialLLC/basis_universal/wiki/basisu_pack-Command-Line-Tool) write channelId 3 (`KTX2_DF_CHANNEL_UASTC_RGBA`) for ASTC LDR files with alpha, so our transcoder can tell that the file has alpha, and 0 (the standard value) for files without alpha. As a result `ktx validate` rejects our ASTC LDR files with alpha (`error-6101`, `error-6028`); this is known and accepted. Standard ASTC LDR files from other tools always have channelId 0, so the transcoder reports them as having no alpha (`get_has_alpha()` is false, and `basisu -info` reports the alpha flag as coming from the "file's DFD alpha channel"). Their texels still decode with their alpha; but the defaults that depend on the file's alpha flag treat them as opaque: for example, BC5 and EAC RG11 targets default to the R,G channels, not R,A.

(For XUASTC LDR and XUBC7, this DFD alpha field — and for XUASTC LDR, the DFD `transferFunction` — are per-file advisory hints for external callers; the authoritative flags are carried inside each level's System Header or slice header, which the decoder uses during decoding.)
 
Our HDR formats (UASTC HDR 4x4, ASTC HDR 6x6, and UASTC HDR 6x6i) don't support alpha channels.

# Key Value Fields

## HDR Range (`ktx_map_range`)

For HDR files we always write the `KTXmapRange` structure, which can be used by a pixel shader to reconstruct the actual float range used in the original source .EXR/.HDR/.DDS file(s):

```
// always little endian
struct ktx_map_range 
{
   float m_scale;  // scale to multiply the sampled values by, default=1.0
   float m_offset; // offset to add after multiplication, always 0.0
};
```

This information is necessary because our compressor will automatically rescale input HDR images that use extreme dynamic ranges beyond values representable using ASTC HDR (which is slightly less than MAX_HALF):

```
// If the input has values higher than this, they need to be linearly scaled so all values are between [0,ASTC_HDR_MAX_VAL], and the linear scaling inverted in the shader.
const float ASTC_HDR_MAX_VAL = 65216.0f; // actually MAX_QLOG12_VAL
```

The compressor prints a warning (currently to stdout) when this rescaling occurs. Note rescaling only ever occurs on images where any texels have RGB channel values larger than `ASTC_HDR_MAX_VAL`.

## Compressor Version

The key `KTXwriter` is set to the NUL terminated string `Basis Universal 3.00` (from `BASISU_LIB_VERSION_STRING`). The format for our library will always be "Basis Universal X.YY", where X is the major version, and YY is the minor version. It replaces any `KTXwriter` key the caller supplies.

## Texture Orientation

When the source images are flipped vertically before compression (`basisu -y_flip`, `basisu_pack -y_flip`, `basis_compressor_params::m_y_flip`, the `cFlagYFlip` / `BU_COMP_FLAGS_Y_FLIP` flag, JavaScript `BasisEncoder.setYFlip(true)`, KTX2 Studio's Y flip checkbox), the encoder writes the `KTXorientation` key with the NUL terminated value `"ru"` (KTX2 specification section 5.2): the first texel in each image is the bottom-left one, for APIs with a bottom-left texture origin such as OpenGL. The key is kept in sorted order with the other keys. It describes the data only; the transcoder doesn't flip anything.

* Without a Y flip no `KTXorientation` key is written (the files are unchanged), which means `"rd"` (top-left origin).
* Cubemaps never get the key: the specification (section 3.6) requires all cubemap faces to be `"rd"`. A Y flipped cubemap is still flipped, and a warning is printed.
* 2D arrays and video frames (written as 2D arrays) use the same `"ru"` for every layer, as the specification requires.
* Keys starting with `KTX`/`ktx` are reserved by KTX2, so the C API, Python and `basis_compress_internal()` reject a user-supplied `KTXorientation` key (as they reject `KTXwriter`); with the C++ `basis_compressor_params::m_key_values`, the encoder's `"ru"` replaces a user-supplied `KTXorientation` key when Y flipping.
* `basisu_pack -y_flip` does the same in its own KTX2 writer: `"ru"` for 2D textures and 2D arrays, no key and the same warning for cubemaps and cubemap arrays, the keys in sorted order (e.g. `DeblockFilterID`, `KTXmapRange`, `KTXorientation`, `KTXwriter`, `LDRUpconversionMultiplier`). Its .DDS, .KTX (KTX1) and .astc outputs record no orientation.

The .basis format records the same thing with its `cBASISHeaderFlagYFlipped` header flag (`basisu_file_info::m_y_flipped`).

## Deblocking Filter ID

XUASTC LDR and ASTC LDR files may carry a `DeblockFilterID` key. It says whether the content was encoded for the 5-tap deblocking filter described on [Shader and In-Loop Deblocking](Shader-and-In-Loop-Deblocking):

- The encoder writes the NUL terminated value `"1"` (filter ID 1) when the file's block size was encoded with deblocking (by default: 10x8 and larger, and the 40-64 texel block sizes at low `-quality` or high `-lrdo` levels; see [Command line](Shader-and-In-Loop-Deblocking#command-line-basisu-tool)). It writes no key otherwise.
- A reader treats the ID as 1 when `len >= 1 && val[0] == '1' && (len == 1 || val[1] == 0)` — i.e. the value's first byte is ASCII `'1'` and that byte is the last one or is followed by a NUL byte (`"1"`, `"1\0"`, or any NUL-terminated `"1\0..."` value; writers emit `"1\0"`). Any other value, or a missing key, means ID 0: no deblocking. Other values are reserved.
- The key never changes the decoded ASTC blocks. It tells a transcoder (when the caller passes neither deblocking decode flag) or a renderer whether to deblock. The transcoder reads it for ASTC LDR and XUASTC LDR files only (`ktx2_transcoder::get_deblocking_filter_index()`); HDR formats are never deblocked.
- [basisu_pack](https://github.com/BinomialLLC/basis_universal/wiki/basisu_pack-Command-Line-Tool) writes the same key in its own KTX2 writer.
- .basis files carry the same key in their key/value section, and v3.0 follows it there too (see [.basis Format Forwards and Backwards Compatibility](https://github.com/BinomialLLC/basis_universal/wiki/.basis-Format-Forwards-and-Backwards-Compatibility) for older transcoders).

The full contract, including the transcoder's decode flags, is in [The DeblockFilterID KTX2 Key](Shader-and-In-Loop-Deblocking#the-deblockfilterid-ktx2-key) and [XUASTC LDR - Container and KTX2](XUASTC-LDR-Container-and-KTX2#keyvalue-data). This key is not yet standardized by Khronos; its name may change.

## HDR Upconversion Nit Multiplier

The `LDRUpconversionMultiplier` key indicates the HDR texture was automatically upconverted from a 24-bpp SDR/LDR asset. Upconversion is performed by converting the input to linear light (undoing the sRGB transfer function), and then multiplying the normalized linear [0.0, 1.0] intensity range by typically 80–100 nits (where ~100 nits corresponds to SDR reference white).

The value is written as a NUL terminated ASCII decimal number in `printf` `%f` format, always with a `.` decimal point whatever the locale, e.g. `"100.000000"` (the default multiplier, 100, unless changed by the user at compression time). Readers should parse it locale-independently too. This maps SDR white to a physically meaningful absolute luminance level.

This value can be used in a shader to convert sampled HDR values back to a normalized [0,1] linear range by dividing by the multiplier. The resulting normalized value can then be converted from linear to sRGB, as needed.

This scaling is required because the ASTC HDR 6x6 / UASTC HDR 6x6i compressor converts input data to ICtCp and expects the input to be in linear absolute luminance (nits), not normalized relative intensity.

### HDR Upconversion sRGB to Linear Flag

The `LDRUpconversionSRGBToLinear` key indicates whether the input LDR/SDR asset was converted from sRGB to linear light during upconversion. The value written will always be "1", or the key won't be written at all.

# Using the basisu command line tool to dump basic KTX2 header info

Our command line tool can examine our generated .KTX2 files. Example on an XUASTC LDR 8x8 file made with `basisu -xuastc_ldr_8x8 -quality 50 kodim01.png` (default effort, Zstd profile, no mipmaps):

```
>basisu -info kodim01.ktx2

Basis Universal LDR/HDR GPU Texture Supercompression System v3.00.00 (x64)
Copyright (C) 2019-2027 Binomial LLC, All rights reserved
Using SSE 4.1: 1, Transcoder SIMD: SSE 4.1, Multithreading: 1, Zstandard support: 1, OpenCL: 0

Input file "kodim01.ktx2", Format: KTX2
Resolution: 768x512
Block size: 8x8
Mipmap Levels: 1
Texture Array Size (layers): 0
Total Faces: 1 (2D)
Is Texture Video: 0
Deblocking filter ID: 1
KTX2 Supercompression Scheme: XUASTC_LDR
Library Supercompression Format: XUASTC_LDR_8x8
Has Alpha: 0 (file's alpha flag)

KTX2 header vk_format: 0x0 (decimal 0) (VK_FORMAT_UNDEFINED)

Data Format Descriptor (DFD):
DFD length in bytes: 44
DFD color model: 169 (XUASTC_LDR_INTERMEDIATE, basisu's own)
DFD color primaries: 1 (BT709)
DFD transfer func: 2 (SRGB)
DFD flags: 0 (ALPHA_STRAIGHT)
DFD samples: 1
DFD chan0: RGB
DFD hex values:
0x2C,0x0,0x0,0x0,
0x0,0x0,0x0,0x0,
0x2,0x0,0x28,0x0,
0xA9,0x1,0x2,0x0,
0x7,0x7,0x0,0x0,
0x10,0x0,0x0,0x0,
0x0,0x0,0x0,0x0,
0x0,0x0,0x7F,0x0,
0x0,0x0,0x0,0x0,
0x0,0x0,0x0,0x0,
0xFF,0xFF,0xFF,0xFF

Total key values: 2
0. Key: "DeblockFilterID", Value length in bytes: 3 Value String: "1"
1. Key: "KTXwriter", Value length in bytes: 22 Value String: "Basis Universal 3.00"
Levels:
0. Offset: 220, Length: 80721, Uncompressed Length: 0
Image level info:
--- Level Index: 0, Layer Index: 0, Face Index: 0
Orig width/height: 768x512
Width/height: 768x512
Block width/height: 8x8
Num blocks: 96x64, Total blocks: 6144
Alpha flag: false, I-frame flag: false, Primed models: n/a (Zstd profile), Stripes: 3

Success
```

The `Has Alpha` line ends with where its value comes from: `file's alpha flag` for the Basis formats, `file's DFD alpha channel` for standard ASTC LDR, `format can store alpha` or `format can't store alpha` for standard BC (a fixed value per vkFormat), `HDR has no alpha` for UASTC HDR 4x4, UASTC HDR 6x6i and BC6H, and `only a hint: ASTC HDR can store alpha` for plain ASTC HDR at any block size, ASTC HDR 6x6 included.

# Using the KTX command line tool to validate KTX2 files

Here's an example of `ktx info` (KTX-Software v5.0.0-rc2) on a UASTC HDR 6x6i file made by Basis Universal v3.00 with `basisu -hdr_6x6i Desk.exr` (default settings: a v1.6-format stream, hence `rgbSliceType` 0xabcd):

```
>ktx info Desk.ktx2
Validation successful

Header

identifier: «KTX 20»\r\n\x1A\n
vkFormat: VK_FORMAT_UNDEFINED
typeSize: 1
pixelWidth: 644
pixelHeight: 874
pixelDepth: 0
layerCount: 0
faceCount: 1
levelCount: 1
supercompressionScheme: KTX_SS_UASTC_HDR_6x6_INTERMEDIATE
dataFormatDescriptor.byteOffset: 0x68
dataFormatDescriptor.byteLength: 44
keyValueData.byteOffset: 0x94
keyValueData.byteLength: 60
supercompressionGlobalData.byteOffset: 0xd0
supercompressionGlobalData.byteLength: 12

Level Index

Level0.byteOffset: 0xdc
Level0.byteLength: 231355
Level0.uncompressedByteLength: 0

Data Format Descriptor

DFD total bytes: 44
Vendor ID: KHR_DF_VENDORID_KHRONOS
Descriptor type: KHR_DF_KHR_DESCRIPTORTYPE_BASICFORMAT
Version: KHR_DF_VERSIONNUMBER_1_3
Descriptor block size: 40
Flags: 0x0 (KHR_DF_FLAG_ALPHA_STRAIGHT)
Transfer: KHR_DF_TRANSFER_LINEAR
Primaries: KHR_DF_PRIMARIES_BT709
Model: KHR_DF_MODEL_UASTC_HDR_6x6
Dimensions: 6, 6, 1, 1
Plane bytes: 16, 0, 0, 0, 0, 0, 0, 0
Sample 0:
    Qualifiers: 0x80 (KHR_DF_SAMPLE_DATATYPE_FLOAT)
    Channel Id: 0x0 (KHR_DF_CHANNEL_UASTC_HDR_6x6_RGB)
    Length: 128 bits Offset: 0
    Position: 0, 0, 0, 0
    Lower: 0x00000000
    Upper: 0x3f800000

Key/Value Data

KTXmapRange:
    scale: 1.000000
    offset: 0.000000
KTXwriter: Basis Universal 3.00

UASTC HDR6X6 Intermediate Supercompression Global Data


rgbSliceByteLength: 231355
rgbSliceByteOffset: 0
rgbSliceType: 0xabcd
```

Another example, this time a mipmapped texture array with 2 slices, UASTC HDR 6x6i, written by Basis Universal v2.1 (hence `KTXwriter: Basis Universal 2.10`) and shown by an older `ktx` build:

```
>ktx info test_uastc_hdr_6x6i_array_custom_mips.ktx2
Validation successful

Header

identifier: «KTX 20»\r\n\x1A\n
vkFormat: VK_FORMAT_UNDEFINED
typeSize: 1
pixelWidth: 384
pixelHeight: 256
pixelDepth: 0
layerCount: 2
faceCount: 1
levelCount: 8
supercompressionScheme: KTX_SS_UASTC_HDR_6x6_INTERMEDIATE
dataFormatDescriptor.byteOffset: 0x110
dataFormatDescriptor.byteLength: 44
keyValueData.byteOffset: 0x13c
keyValueData.byteLength: 60
supercompressionGlobalData.byteOffset: 0x178
supercompressionGlobalData.byteLength: 192

Level Index

Level0.byteOffset: 0xb2b
Level0.byteLength: 869
Level0.uncompressedByteLength: 0
Level1.byteOffset: 0x7d2
Level1.byteLength: 857
Level1.uncompressedByteLength: 0
Level2.byteOffset: 0x597
Level2.byteLength: 571
Level2.uncompressedByteLength: 0
Level3.byteOffset: 0x352
Level3.byteLength: 581
Level3.uncompressedByteLength: 0
Level4.byteOffset: 0x290
Level4.byteLength: 194
Level4.uncompressedByteLength: 0
Level5.byteOffset: 0x270
Level5.byteLength: 32
Level5.uncompressedByteLength: 0
Level6.byteOffset: 0x254
Level6.byteLength: 28
Level6.uncompressedByteLength: 0
Level7.byteOffset: 0x238
Level7.byteLength: 28
Level7.uncompressedByteLength: 0

Data Format Descriptor

DFD total bytes: 44
Vendor ID: KHR_DF_VENDORID_KHRONOS
Descriptor type: KHR_DF_KHR_DESCRIPTORTYPE_BASICFORMAT
Version: KHR_DF_VERSIONNUMBER_1_3
Descriptor block size: 40
Flags: 0x0 (KHR_DF_FLAG_ALPHA_STRAIGHT)
Transfer: KHR_DF_TRANSFER_LINEAR
Primaries: KHR_DF_PRIMARIES_BT709
Model: KHR_DF_MODEL_UASTC_HDR_6x6
Dimensions: 6, 6, 1, 1
Plane bytes: 16, 0, 0, 0, 0, 0, 0, 0
Sample 0:
    Qualifiers: 0x80 (KHR_DF_SAMPLE_DATATYPE_FLOAT)
    Channel Type: 0x0 (KHR_DF_CHANNEL_UASTC_HDR_6x6_RGB)
    Length: 128 bits Offset: 0
    Position: 0, 0, 0, 0
    Lower: 0x00000000
    Upper: 0x3f800000

Key/Value Data

KTXmapRange:
    scale: 1.000000
    offset: 0.000000
KTXwriter: Basis Universal 2.10

UASTC HDR6X6 Intermediate Supercompression Global Data


rgbSliceByteLength: 440
rgbSliceByteOffset: 0
rgbSliceType: 0xabcd

rgbSliceByteLength: 429
rgbSliceByteOffset: 0x1b8
rgbSliceType: 0xabcd

rgbSliceByteLength: 434
rgbSliceByteOffset: 0
rgbSliceType: 0xabcd

rgbSliceByteLength: 423
rgbSliceByteOffset: 0x1b2
rgbSliceType: 0xabcd

rgbSliceByteLength: 291
rgbSliceByteOffset: 0
rgbSliceType: 0xabcd

rgbSliceByteLength: 280
rgbSliceByteOffset: 0x123
rgbSliceType: 0xabcd

rgbSliceByteLength: 296
rgbSliceByteOffset: 0
rgbSliceType: 0xabcd

rgbSliceByteLength: 285
rgbSliceByteOffset: 0x128
rgbSliceType: 0xabcd

rgbSliceByteLength: 105
rgbSliceByteOffset: 0
rgbSliceType: 0xabcd

rgbSliceByteLength: 89
rgbSliceByteOffset: 0x69
rgbSliceType: 0xabcd

rgbSliceByteLength: 16
rgbSliceByteOffset: 0
rgbSliceType: 0xabcd

rgbSliceByteLength: 16
rgbSliceByteOffset: 0x10
rgbSliceType: 0xabcd

rgbSliceByteLength: 14
rgbSliceByteOffset: 0
rgbSliceType: 0xabcd

rgbSliceByteLength: 14
rgbSliceByteOffset: 0xe
rgbSliceType: 0xabcd

rgbSliceByteLength: 14
rgbSliceByteOffset: 0
rgbSliceType: 0xabcd

rgbSliceByteLength: 14
rgbSliceByteOffset: 0xe
rgbSliceType: 0xabcd
```
