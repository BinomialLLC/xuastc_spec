# XUASTC LDR - Arithmetic Profile
Copyright (C) 2025-2026 Binomial LLC. All rights reserved except as granted under the [Apache 2.0 LICENSE](https://github.com/BinomialLLC/basis_universal/blob/master/LICENSE). If you modify the Basis Universal source code, specifications, or wiki documents and redistribute the files, you must cause any modified files to carry prominent notices stating that you changed the files (see Apache 2.0 §4(b)).

# Table of Contents

- [Introduction](#introduction)
- [Mipmap Data Profile Selection](#mipmap-data-profile-selection)
- [Profile Header - Full Arithmetic](#profile-header---full-arithmetic)
- [Profile Header - Hybrid](#profile-header---hybrid)
  - [Hybrid Side Streams](#hybrid-side-streams)
- [System Header (Both Profiles)](#system-header-both-profiles)
- [Mip-Map Decoding](#mip-map-decoding)
  - [Global grouped_trial_modes class](#global-grouped_trial_modes-class)
  - [Constants/Enums](#constantsenums)
  - [Constants and Arithmetic Decoding Models](#constants-and-arithmetic-decoding-models)
  - [Model Summary](#model-summary)
  - [Temporary State Using During Decoding](#temporary-state-using-during-decoding)
  - [High-Level Block Decoding](#high-level-block-decoding)
  - [Solid Block Decoding](#solid-block-decoding)
  - [Non-Solid Block Decoding](#non-solid-block-decoding)
  - [decode_full_astc_config() function](#decode_full_astc_config-function)
  - [decode_endpoints_for_block() function](#decode_endpoints_for_block-function)
  - [decode_weights_for_block() function](#decode_weights_for_block-function)
- [End of Level and Consumption Rules](#end-of-level-and-consumption-rules)
- [Error Conditions](#error-conditions)
- [Reference Implementation Notes (Informative)](#reference-implementation-notes-informative)

# Introduction

The arithmetic/range coding profile supports two modes:
- **Full arithmetic**: Block metadata, endpoint data, and weight data are arithmetic coded (Zstd is not used at all).
- **Hybrid arithmetic/Zstd**: All weight data is coded with Zstd (just like the full Zstd profile) for faster transcoding. All other data is encoded the same way as full arithmetic mode.

[Said-style arithmetic/range coding](https://github.com/richgel999/FastAC) (paper [here](https://arxiv.org/abs/2302.00819)) is used by the arithmetic/range profile due to its flexibility, excellent documentation, optional optimizations, the availability of a fully independent implementation (FastAC), and its ability to efficiently support hundreds of contexts. The full low-level entropy decoder is fully described in detail [here](XUASTC-LDR-Range-Coding).

The range coder supports binary and multi-alphabet symbols with adaptive context modeling, unsigned integers using [Truncated Binary Encoding](https://en.wikipedia.org/wiki/Truncated_binary_encoding), and plain bits or unsigned integers of various bit lengths.

All data (including raw bits) in the full arithmetic profile is sent via the arithmetic coder in a single large sequential stream (fully within the "arithmetic" section). In the hybrid profile the weight related data is sent in numerous additional Zstd compressed or uncompressed sections, very similar to the full Zstd profile.

For readers familiar with video codecs, this profile is conceptually similar to CABAC-style decoding operating purely in intra mode, except that the output consists of ASTC logical blocks rather than pixels.

# Mipmap Data Profile Selection

The first byte of the compressed mipmap data indicates the profile (or syntax) used to compress the level's texture data:

```
enum xuastc_ldr_syntax
{
    cFullArith = 0,
    cHybridArithZStd = 1,
    cFullZStd = 2
};

// Striped containers (v3.0), see XUASTC LDR - Stripes and Model Priming
const uint32_t XUASTC_LDR_STRIPED_ARITH_SYNTAX = 3;   // striped and/or model-primed full arithmetic level
const uint32_t XUASTC_LDR_STRIPED_HYBRID_SYNTAX = 4;  // striped and/or model-primed hybrid level
const uint32_t XUASTC_LDR_STRIPED_ZSTD_SYNTAX = 5;    // striped full Zstd level
```

If the first byte is `cFullArith` (0), the full arithmetic profile is used, and if `cHybridArithZStd` (1) the hybrid arithmetic+Zstd profile is used. Syntax bytes 3 and 4 are striped and/or model-primed containers of full arithmetic and hybrid data, and 5 a striped container of full Zstd data: see [XUASTC LDR - Stripes and Model Priming](XUASTC-LDR-Stripes). The reference encoder writes them by default. This document covers these two cases, and the other case (`cFullZStd`, which doesn't use Said-style arithmetic coding at all) is covered in the main specification [here](XUASTC-LDR-Specification#system-header).

# Profile Header - Full Arithmetic

In the full arithmetic profile, there is no profile header after the first byte (`cFullArith`, or 0). The mipmap level's arithmetic coded data immediately follows this byte, and runs to the end of the level's data (the arithmetic section is `level size - 1` bytes). It must be at least 5 bytes long (`ArithMinExpectedDataBufSize`): a decoder MUST reject a shorter level. The arithmetic decoder is initialized on the whole section (see [Decoder State](XUASTC-LDR-Range-Coding#decoder-state-arith_dec)), and the section starts with the [System Header](#system-header-both-profiles).

Top-Level Layout:

```
+----------------------------------------+
| syntax byte (cFullArith or 0)          |
+----------------------------------------+
| arithmetic coded data                  |
+----------------------------------------+
```

# Profile Header - Hybrid

In the hybrid profile, the mipmap level's data is prefixed by a 45 byte little endian header, and is then followed by various sections of arithmetic coded, Zstd compressed or uncompressed data:

Top-Level Layout:

```
+----------------------------------------+
| syntax byte (cHybridArithZStd or 1)    |
+----------------------------------------+
| arithmetic coded data                  |
+----------------------------------------+
| mean0 (Zstd)                           |
| mean1 (Zstd)                           |
| run (Zstd)                             |
| coeff (Zstd)                           |
| sign (uncompressed/raw bits)           |
+----------------------------------------+
| weight2_bits (Zstd)                    |
| weight3_bits (Zstd)                    |
| weight4_bits (Zstd)                    |
| weight8_bytes (Zstd)                   |
+----------------------------------------+
```

There is one section of arithmetic coded data (which must always be present), up to eight sections of Zstd compressed data, and the uncompressed sign bits section. The minimum size of the arithmetic coded section is 5 bytes. A section length of 0 bytes indicates that this section is not present. The header and the sections must fit in the level's data. Bytes after the last section are not an error: decoders ignore them (this space may be used for future expansion), and encoders don't write any.

The sections are stored back to back right after the 45 byte header, in the header's field order: the arithmetic section (`m_arith_bytes_len` bytes), then mean0, mean1, run, coeff, sign, weight2, weight3, weight4 and weight8. A decoder MUST reject the level if:

- the level is shorter than 45 bytes;
- `m_arith_bytes_len < 5`;
- 45 + the sum of the 10 section lengths (`m_arith_bytes_len` through `m_weight8_bytes_len`, summed in at least 64 bits) exceeds the level size.

Encoders write `m_unused` as 0; decoders ignore it.

The Zstd sections follow the same rules as in the [full Zstd profile](XUASTC-LDR-Specification#section-and-bit-reading-rules): query frame 0's declared `Frame_Content_Size` via your Zstd library's standard public API (must be present, use no external dictionary, and be `<= INT32_MAX`), verify any trailing XXH64 content checksum, and decompress the non-empty section (e.g. bounded one-shot `ZSTD_decompressDCtx()`) to exactly that size. A decoder must also reject a level whose 8 Zstd sections' declared content sizes (any one of them, or their sum) exceed `num_blocks × 576` bytes, checked before anything is decompressed or allocated: see [Zstd Side Section Content Sizes and Size Bound](XUASTC-LDR-Specification#zstd-side-section-content-sizes-and-size-bound). `num_blocks` comes from the arithmetic section's [System Header](#system-header-both-profiles). The sign section is not Zstd compressed and isn't counted. Reading past the end of a side section is an error.

The first byte must be `cHybridArithZStd` (1), which is also the first byte of the 45 byte header.

```
#pragma pack(push, 1)
struct xuastc_ldr_arith_header
{
    uint8_t m_flags; // must be cHybridArithZStd (1)
    uint32_t m_arith_bytes_len; // byte size of arithmetic/range coded section
    uint32_t m_mean0_bits_len; // Zstd, byte size of mean0_bits section
    uint32_t m_mean1_bytes_len; // Zstd, byte size of mean1_bytes section
    uint32_t m_run_bytes_len; // Zstd, byte size of run_bytes section
    uint32_t m_coeff_bytes_len; // Zstd, byte size of coeff_bytes section
    uint32_t m_sign_bits_len; // always uncompressed
    uint32_t m_weight2_bits_len; // Zstd, 2-bit weights (4 per byte), up to BISE_4_LEVELS
    uint32_t m_weight3_bits_len; // Zstd, 3-bit weights stored in 4-bit nibbles (2 per byte), up to BISE_8_LEVELS
    uint32_t m_weight4_bits_len; // Zstd, 4-bit weights (2 per byte), up to BISE_16_LEVELS
    uint32_t m_weight8_bytes_len; // Zstd, 8-bit weights (1 per byte), up to BISE_32_LEVELS
    uint32_t m_unused; // Future expansion
};
#pragma pack(pop)
```

## Hybrid Side Streams

After Zstd decompression (the sign section is used as stored), each of the 9 side sections is read by its own independent reader, with its own read position that is never reset (not per block, plane or row): values are consumed strictly in decoding order (raster block order, then plane, then weight or zigzag position). The readers follow the full Zstd profile's [bit order rules](XUASTC-LDR-Specification#section-and-bit-reading-rules): a packed value is read LSB first within its byte, values never cross bytes, and an 8-bit read takes the next whole byte. Each stream has a single value width:

| Stream | Value width | Contents (per value) | Valid range |
|---|---|---|---|
| `mean0_bits` | 4 bits (2 per byte, low nibble first) | DCT DC symbol of a plane with 9 DC levels | 0..8 |
| `mean1_bytes` | 8 bits | DCT DC symbol of a plane with 33 DC levels | 0..32 |
| `run_bytes` | 8 bits | DCT zero run length, or 64 = end of block | see [decode_weights_for_block()](#decode_weights_for_block-function) |
| `coeff_bytes` | 8 bits | DCT AC magnitude - 1 | 0..255 (magnitude 1..256) |
| `sign_bits` | 1 bit (8 per byte, LSB first) | DCT AC sign, 1 = negative | 0..1 |
| `weight2_bits` | 2 bits (4 per byte) | weight DPCM residual, weight ranges with <= 4 levels | 0..levels-1 |
| `weight3_bits` | 4 bits (2 per byte) | weight DPCM residual, 5..8 levels (3-bit values stored in nibbles) | 0..levels-1 |
| `weight4_bits` | 4 bits (2 per byte) | weight DPCM residual, 9..16 levels | 0..levels-1 |
| `weight8_bytes` | 8 bits | weight DPCM residual, more than 16 levels | 0..levels-1 |

A read past the end of any side stream makes the level invalid. Encoders MUST write values within the "Valid range" column; the magnitude range follows [Weight Grid DCT](XUASTC-LDR-Weight-Grid-DCT). (See [Reference Implementation Notes](#reference-implementation-notes-informative) for how the current C++ and Rust decoders handle out-of-range hybrid DC and weight DPCM fields.)

# System Header (Both Profiles)

The following small System Header is always present at the beginning of the arithmetic coded section. It's coded using raw bits via [`arith_dec::get_bits()`](XUASTC-LDR-Range-Coding#decode-multiple-bits-get_bits-num_bits-from-1-to-max_put_bits_len20) and [`arith_dec::get_bit()`](XUASTC-LDR-Range-Coding#decode-single-bit-get_bit) (i.e. *through the arithmetic/range coder*, not directly as raw bitstream bits):

| Field                 | Bits         | Primitive      |
| --------------------- | ------------ | -------------- |
| Stream Version        | 5            | `get_bits(5)`  |
| ASTC Block Size Index | 4            | `get_bits(4)`  |
| sRGB Decode Flag      | 1            | `get_bit()`    |
| Actual Width          | 16           | `get_bits(16)` |
| Actual Height         | 16           | `get_bits(16)` |
| Has Alpha             | 1            | `get_bit()`    |
| Use DCT               | 1            | `get_bits(1)`  |
| DCT Q (dct_q)×2       | 8 (optional) | `get_bits(8)`  |

This header is interpreted in the same way as the Zstd profile's [System Header](XUASTC-LDR-Specification#system-header). The Stream Version must be 1.

`DCT Q` is only present if `Use DCT` is 1. It's an 8-bit field in [1,200]: Q = field / 2.0, so Q is in (0,100], in steps of 0.5. A field value of 0 is invalid. Width and height must both be >= 1.

The sRGB Decode Flag and the Has Alpha flag are read with [`arith_dec::get_bit()`](XUASTC-LDR-Range-Coding#decode-single-bit-get_bit), not `get_bits(1)`; every other field (including Use DCT) is read with `get_bits()`.

Exact read sequence, with the checks a decoder MUST make:

```
version = dec.get_bits(5)                 // ARITH_HEADER_MARKER_BITS
if (version != 1) fail()                  // ARITH_HEADER_MARKER
block_size_index = dec.get_bits(4)
if (block_size_index >= 14) fail()        // NUM_ASTC_BLOCK_SIZES
srgb_decode = dec.get_bit()
width  = dec.get_bits(16)
height = dec.get_bits(16)
if (width < 1 or width > 65535 or height < 1 or height > 65535) fail()
has_alpha = dec.get_bit()
use_dct   = dec.get_bits(1)               // valid values {0, 1}; decoders may reject >= 2 or test != 0
q_field = 0
if (use_dct != 0)
{
  q_field = dec.get_bits(8)
  if (q_field < 1 or q_field > 200) fail()  // dct_q = q_field / 2.0 must be in (0, 100]
}
```

The number of [logical ASTC blocks](XUASTC-LDR-log_astc_block-Structure) to be decoded below is computed as `floor((actual_width+block_width-1)/block_width)` and `floor((actual_height+block_height-1)/block_height)`.

---

# Mip-Map Decoding

The following sections reference these other references or resources:

* [XUASTC LDR Arithmetic/Range Decoding](XUASTC-LDR-Range-Coding)
* The [`astc_helpers` namespace](https://github.com/BinomialLLC/basis_universal/blob/master/transcoder/basisu_astc_helpers.h), directly based off the ASTC specification
* The [`log_astc_block` structure](XUASTC-LDR-log_astc_block-Structure), also directly based off the ASTC specification
* The [Reuse XY Delta Table](XUASTC-LDR-Specification#appendix-3-reuse-xy-delta-table).

---

## Global grouped_trial_modes class

The `grouped_trial_modes` class (or struct in the C++ transcoder source code) is used during XUASTC LDR configuration (or "trial mode") decoding. It is initialized once, for each block size, at library init time. This class organizes the XUASTC LDR configuration (or latent) space into a set of buckets in a multi-dimensional array, where each bucket contains an array of trial mode indices. This array is used during decoding trial mode indices.

```pseudo
// Trial Mode (XUASTC configuration) description structure
struct trial_mode
{
    // Grid dimension
    uint32_t m_grid_width;
    uint32_t m_grid_height;
    // ASTC CEM index
    uint32_t m_cem;
    // dual plane CCS index, or -1
    int m_ccs_index;
    // endpoint and weight ISE range
    uint32_t m_endpoint_ise_range;
    uint32_t m_weight_ise_range;
    // number of partitions: [1,3]
    uint32_t m_num_parts;
};

grouped_trial_modes g_grouped_encoder_trial_modes[astc_helpers::cTOTAL_BLOCK_SIZES];

const OTM_NUM_CEMS = 14; // 0-13 (13=highest valid LDR CEM)
const OTM_NUM_SUBSETS = 3; // 1-3
const OTM_NUM_CCS = 5; // -1 to 3
const OTM_NUM_GRID_SIZES = 2; // 0=small or 1=large (grid_w>=block_w-1 and grid_h>=block_h-1)
const OTM_NUM_GRID_ANISOS = 3; // 0: gw*bh == gh*bw (isotropic), 1: gw*bh > gh*bw (X-dominant), 2: gw*bh < gh*bw (Y-dominant)

// Calculate weight grid anisotropy index from grid and block dimensions using integer math
uint32_t calc_grid_aniso_val(uint32_t gw, uint32_t gh, uint32_t bw, uint32_t bh)
{
    assert((gw > 0) && (gh > 0));
    assert((bw > 0) && (bh > 0));
    assert((gw <= 12) && (gh <= 12) && (bw <= 12) && (bh <= 12));
    assert((gw <= bw) && (gh <= bh));
                
    // Compare gw/bw vs. gh/bh using integer math:
    // gw*bh >= gh*bw  -> X-dominant (1), else Y-dominant (2)
    const uint32_t lhs = gw * bh;
    const uint32_t rhs = gh * bw;

    // Equal (isotropic), X=Y
    if (lhs == rhs)
        return 0;

    // Anisotropic - 1=X, 2=Y
    return (lhs >= rhs) ? 1 : 2;
}

class grouped_trial_modes
{
public:
    std::vector<uint32_t> m_tm_groups[OTM_NUM_CEMS][OTM_NUM_SUBSETS][OTM_NUM_CCS][OTM_NUM_GRID_SIZES][OTM_NUM_GRID_ANISOS]; // indices of encoder trial modes in each bucket

    // Add a new XUASTC trial mode description to the correct bucket
    void add(uint32_t block_width, uint32_t block_height,
        const trial_mode& tm, uint32_t tm_index)
    {
        const uint32_t cem_index = tm.m_cem;
        assert(cem_index < OTM_NUM_CEMS);

        const uint32_t subset_index = tm.m_num_parts - 1;
        assert(subset_index < OTM_NUM_SUBSETS);

        const uint32_t ccs_index = tm.m_ccs_index + 1;
        assert(ccs_index < OTM_NUM_CCS);

        const uint32_t grid_size = (tm.m_grid_width >= (block_width - 1)) && (tm.m_grid_height >= (block_height - 1));
        const uint32_t grid_aniso = calc_grid_aniso_val(tm.m_grid_width, tm.m_grid_height, block_width, block_height);

        // Get the bucket reference
        auto &v = m_tm_groups[cem_index][subset_index][ccs_index][grid_size][grid_aniso];

        // Add the trial mode index to the bucket
        v.push_back(tm_index);
    }
}
```

To initialize this table: for each block size, iterate through all trial modes (defined in the [XUASTC LDR specification - Appendix 2: Encoded XUASTC LDR Block Configuration Table](XUASTC-LDR-Specification#appendix-2-encoded-xuastc-ldr-configuration-table)), and add each one using `grouped_trial_modes::add()`. During iteration reject any trial modes with weight grids larger than each block size.

The `get_tm_candidates()` function below, which is used by the decoder to determine trial mode indices, accesses this array.

---

## Constants/Enums

```pseudo
// Shared constants/enums
const REUSE_XY_DELTA_BITS = 5;
const NUM_REUSE_XY_DELTAS = 1 << REUSE_XY_DELTA_BITS;

const PART_HASH_BITS = 6u;
const PART_HASH_SIZE = 1u << PART_HASH_BITS;

// Partition hash table index of a unique partition pattern index (Fibonacci hashing, unsigned 32-bit wrapping multiply)
uint32_t part_hash_index(uint32_t x)
{
    return (x * 2654435769u) & (PART_HASH_SIZE - 1);
}

const TM_HASH_BITS = 7u; // full Zstd profile only (the arithmetic profiles have no trial mode hash)
const TM_HASH_SIZE = 1u << TM_HASH_BITS;

// RAW mode configuration reuse symbols: 0 = left, 1 = upper, 2 = upper-left (diagonal), 3 (= cMaxConfigReuseNeighbors) = decode a new configuration
const cMaxConfigReuseNeighbors = 3;

enum xuastc_mode
{
	cMODE_SOLID = 0,
	cMODE_RAW = 1,

	// Full cfg, partition ID, and all endpoint value reuse.
	cMODE_REUSE_CFG_ENDPOINTS_LEFT = 2,
	cMODE_REUSE_CFG_ENDPOINTS_UP = 3,
	cMODE_REUSE_CFG_ENDPOINTS_DIAG = 4,

	cMODE_RUN = 5,

	cMODE_TOTAL,
};

const ARITH_HEADER_MARKER_BITS = 5;
const ARITH_HEADER_MARKER = 0x01;
const FINAL_SYNC_MARKER_BITS = 8;
const FINAL_SYNC_MARKER = 0xAF;
const DCT_RUN_LEN_EOB_SYM_INDEX = 64;
const DCT_MEAN_LEVELS0 = 9;
const DCT_MEAN_LEVELS1 = 33;
const DCT_MAX_ARITH_COEFF_MAG = 255;
```

---

## Constants and Arithmetic Decoding Models

The following [arithmetic models](XUASTC-LDR-Range-Coding#binary-model-arith_bit_model) must be initialized before decoding.

```
// Declare models used during decompression

arith::arith_data_model mode_model((uint32_t)xuastc_mode::cMODE_TOTAL);

arith::arith_data_model solid_color_dpcm_model[4];
for (uint32_t i = 0; i < 4; i++)
	solid_color_dpcm_model[i].init(256, true);

arith::arith_data_model raw_endpoint_models[astc_helpers::TOTAL_ENDPOINT_ISE_RANGES];
for (uint32_t i = 0; i < astc_helpers::TOTAL_ENDPOINT_ISE_RANGES; i++)
	raw_endpoint_models[i].init(astc_helpers::get_ise_levels(astc_helpers::FIRST_VALID_ENDPOINT_ISE_RANGE + i));

arith::arith_data_model dpcm_endpoint_models[astc_helpers::TOTAL_ENDPOINT_ISE_RANGES];
for (uint32_t i = 0; i < astc_helpers::TOTAL_ENDPOINT_ISE_RANGES; i++)
	dpcm_endpoint_models[i].init(astc_helpers::get_ise_levels(astc_helpers::FIRST_VALID_ENDPOINT_ISE_RANGE + i));
		
arith::arith_bit_model is_base_ofs_model;
arith::arith_bit_model use_dct_model[4];
arith::arith_bit_model use_dpcm_endpoints_model;

arith::arith_data_model cem_index_model[8];
for (uint32_t i = 0; i < 8; i++)
	cem_index_model[i].init(OTM_NUM_CEMS);

arith::arith_data_model subset_index_model[OTM_NUM_SUBSETS];
for (uint32_t i = 0; i < OTM_NUM_SUBSETS; i++)
	subset_index_model[i].init(OTM_NUM_SUBSETS);

arith::arith_data_model ccs_index_model[OTM_NUM_CCS];
for (uint32_t i = 0; i < OTM_NUM_CCS; i++)
	ccs_index_model[i].init(OTM_NUM_CCS);

arith::arith_data_model grid_size_model[OTM_NUM_GRID_SIZES];
for (uint32_t i = 0; i < OTM_NUM_GRID_SIZES; i++)
	grid_size_model[i].init(OTM_NUM_GRID_SIZES);

arith::arith_data_model grid_aniso_model[OTM_NUM_GRID_ANISOS];
for (uint32_t i = 0; i < OTM_NUM_GRID_ANISOS; i++)
	grid_aniso_model[i].init(OTM_NUM_GRID_ANISOS);

arith::arith_data_model dct_run_len_model; // [0,63] or 64=EOB
arith::arith_data_model dct_coeff_mag; // [1,255] (blocks with larger mags go DPCM)
arith::arith_data_model weight_mean_models[2];
arith::arith_data_model raw_weight_models[astc_helpers::TOTAL_WEIGHT_ISE_RANGES];

// use_fast_decoding is true only in the hybrid profile (cHybridArithZStd). In full arithmetic profile (cFullArith) it is false.
// None of these 4 weight/DCT models are read in the hybrid profile (their data lives in the side streams; see XUASTC-LDR-Stripes).

if (!use_fast_decoding)
{
	// Models used for weight decompression in pure arithmetic mode.
	dct_run_len_model.init(65);
	dct_coeff_mag.init(255);

	weight_mean_models[0].init(DCT_MEAN_LEVELS0);
	weight_mean_models[1].init(DCT_MEAN_LEVELS1);
	
	for (uint32_t i = 0; i < astc_helpers::TOTAL_WEIGHT_ISE_RANGES; i++)
		raw_weight_models[i].init(astc_helpers::get_ise_levels(astc_helpers::FIRST_VALID_WEIGHT_ISE_RANGE + i));
}

// Not initialized here: a submode model is created (init(bucket size, true)) the first time its combination is used, see decode_full_astc_config()
arith::arith_data_model submode_models[OTM_NUM_CEMS][OTM_NUM_SUBSETS][OTM_NUM_CCS][OTM_NUM_GRID_SIZES][OTM_NUM_GRID_ANISOS];

arith::arith_bit_model endpoints_use_bc_models[4];

arith::arith_data_model endpoint_reuse_delta_model(NUM_REUSE_XY_DELTAS); // symbol from ASTC HDR 6x6 and XUASTC LDR Zstd profile
		
arith::arith_data_model config_reuse_model[4];
for (uint32_t i = 0; i < 4; i++)
	config_reuse_model[i].init(4);

arith::arith_gamma_contexts m_run_len_contexts;

arith::arith_bit_model use_part_hash_model[4];
arith::arith_data_model part2_hash_index_model(PART_HASH_SIZE, true);
arith::arith_data_model part3_hash_index_model(PART_HASH_SIZE, true);

// Striped container with flags bit 0 (primed models): prime the models now, see XUASTC LDR - Stripes and Model Priming
```

A model declared without `init()` (an `arith_bit_model`, or the gamma contexts' bit models) starts in its reset state (see [Binary Model](XUASTC-LDR-Range-Coding#binary-model-arith_bit_model)). A data model constructed with a symbol count (`mode_model(6)`, `endpoint_reuse_delta_model(32)`, ...) is `init()`'ed with `faster_update = false` unless `true` is passed.

**Lifetime:** all models, the gamma contexts, the partition hash tables (below) and the submode models are created and initialized once per legacy level (or once per stripe of a striped container, see [Stripes](XUASTC-LDR-Stripes#the-stripe-edge-rule)) before the first block is decoded, and are never reset, re-initialized or halved other than by the models' own adaptive updates until the level (stripe) ends. If the level uses [model priming](XUASTC-LDR-Stripes#model-priming-flags-bit-0), the models listed there are primed right after this initialization, before the first block; legacy levels (syntax 0 and 1) are never primed.

## Model Summary

`n` is the alphabet size. "Context" is how the array element is selected. A 2-bit **neighbor context** is `ctx = (left ? left.F : 1) | ((upper ? upper.F : 1) << 1)` for a `prev_block_state` boolean field F, where `left` and `upper` are the left and upper neighbors' predictor states (null if unavailable: `bx == 0`, or the first block row of the level or stripe), so a missing neighbor counts as 1.

| Model | n | faster_update | Context (array index) | Profiles |
|---|---|---|---|---|
| `mode_model` | 6 | no | - | both |
| `solid_color_dpcm_model[4]` | 256 | yes | channel R, G, B, A (A only if Has Alpha) | both |
| `raw_endpoint_models[17]` | levels of endpoint ISE range `4 + i` (6 .. 256) | no | `endpoint_ise_range - 4` | both |
| `dpcm_endpoint_models[17]` | levels of endpoint ISE range `4 + i` | no | `endpoint_ise_range - 4` | both |
| `is_base_ofs_model` | bit | - | - | both |
| `use_dct_model[4]` | bit | - | neighbor context, F = `m_used_weight_dct` | both |
| `use_dpcm_endpoints_model` | bit | - | - | both |
| `cem_index_model[8]` | 14 | no | `cem_to_ldrcem_index(pred.m_base_cem_index)` | both |
| `subset_index_model[3]` | 3 | no | `pred.m_subset_index` | both |
| `ccs_index_model[5]` | 5 | no | `pred.m_ccs_index` | both |
| `grid_size_model[2]` | 2 | no | `pred.m_grid_size` | both |
| `grid_aniso_model[3]` | 3 | no | `pred.m_grid_aniso` | both |
| `dct_run_len_model` | 65 (0..63 = zero run, 64 = EOB) | no | - | full arithmetic only |
| `dct_coeff_mag` | 255 (magnitude - 1) | no | - | full arithmetic only |
| `weight_mean_models[2]` | 9, 33 | no | 0 if the weight range has <= 8 levels (9 DC levels), else 1 (33 DC levels) | full arithmetic only |
| `raw_weight_models[12]` | levels of weight ISE range `i` (2 .. 32) | no | `weight_ise_range` | full arithmetic only |
| submode models | bucket size (>= 2) | yes | the decoded (CEM, subsets, CCS, grid size, grid aniso) bucket; created on first use | both |
| `endpoints_use_bc_models[4]` | bit | - | neighbor context, F = `m_first_endpoint_uses_bc` | both |
| `endpoint_reuse_delta_model` | 32 | no | - | both |
| `config_reuse_model[4]` | 4 | no | neighbor context, F = `m_reused_full_cfg` | both |
| `m_run_len_contexts` | gamma (3 prefix + 4 tail bit models) | - | see [`decode_gamma`](XUASTC-LDR-Range-Coding#decode-gamma-decode_gamma-using-arith_gamma_contexts-ctxs) | both |
| `use_part_hash_model[4]` | bit | - | neighbor context, F = `m_used_part_hash` | both |
| `part2_hash_index_model`, `part3_hash_index_model` | 64 | yes | 2 or 3 partitions | both |

`pred` is the left neighbor's state if available, else the upper neighbor's (see `decode_full_astc_config()`). If neither is available, the five configuration contexts use the defaults CEM = `CEM_LDR_RGB_DIRECT`, subset index 0, CCS index 0, grid size 0 and grid anisotropy 0. In the hybrid profile the four "full arithmetic only" models are never initialized or used (their data is in the side streams), unless a primed striped container initializes some of them for priming (see [Stripes](XUASTC-LDR-Stripes#model-priming-flags-bit-0)); either way hybrid never decodes with them.

---

## Temporary State Using During Decoding

The following temporary state is used during decompression. `num_blocks_x`, and `num_blocks_y` are computed from the System Header fields.

```
// The decoded ASTC logical blocks (only need 8 mipmap rows)
vector2D<astc_helpers::log_astc_block> log_blocks;
log_blocks.resize(num_blocks_x, 8);

// Ensure all logical blocks are cleared
memset(log_blocks.get_ptr(), 0, log_blocks.size_in_bytes());

// Additional block state, used for prediction purposes
struct prev_block_state
{
    bool m_was_solid_color;
    bool m_used_weight_dct;
    bool m_first_endpoint_uses_bc;
    bool m_reused_full_cfg;
    bool m_used_part_hash;

    int m_tm_index; // -1=invalid (solid color block)
    uint32_t m_base_cem_index; // doesn't include base+ofs
    uint32_t m_subset_index, m_ccs_index, m_grid_size, m_grid_aniso;

    prev_block_state()
    {
        clear();
    }

    void clear()
    { 
        // The decoder will explicitly set m_tm_index to -1 for solid-color blocks.
        memset(this, 0, sizeof(*this));
    }
};
		
vector2D<prev_block_state> prev_block_states;

// We need 2 rows of per-block prediction state
prev_block_states.resize(num_blocks_x, 2);

// Current run length
uint32_t cur_run_len = 0;

// 2 and 3 subset partition hash tables
int part2_hash[PART_HASH_SIZE];
std::fill(part2_hash, part2_hash + PART_HASH_SIZE, -1);

int part3_hash[PART_HASH_SIZE];
std::fill(part3_hash, part3_hash + PART_HASH_SIZE, -1);
```

---

## High-Level Block Decoding

This section describes the top-level process for reconstructing a mipmap level into a 2D array of logical ASTC blocks, which can be immediately stored as physical ASTC blocks, or transcoded to another GPU texture format such as BC7. After the System Header is decoded, the working buffers are initialized, and the temporary state is initialized, blocks are processed in raster order (left to right, top to bottom) using small rolling histories of previously decoded blocks and predictor state (`log_blocks` and `prev_block_states`).

For each block, the decoder first checks for an active run and, if present, replicates the previous block and associated predictor state. Otherwise it decodes a per-block mode symbol from the arithmetic stream and dispatches to the appropriate decoding path: solid-color blocks, run commands, or non-solid blocks (raw or reuse-based). Each decoded block updates predictor state fields that influence subsequent context modeling, and decoding continues until all blocks are produced and the final stream sync marker is verified.

```pseudo
// Inputs from the previously decoded System Header:
block_width, block_height
actual_width, actual_height
has_alpha
use_dct (global flag), dct_q

num_blocks_x = (actual_width  + block_width  - 1) / block_width // integer division 
num_blocks_y = (actual_height + block_height - 1) / block_height // integer division

// Previously defined output logical blocks, and temporary state:
// log_blocks, prev_block_states

cur_run_len = 0

// first_row = 0 and last_row = num_blocks_y for a legacy blob. A stripe of a striped container (see XUASTC LDR - Stripes and
// Model Priming) decodes only its rows [first_row, last_row), with fresh state and models (primed if the container says so).
for (by = first_row; by < last_row; by++)
{
  for (bx = 0; bx < num_blocks_x; bx++)
  {
    prev_block_state& new_state = prev_block_states(bx, by & 1)
    new_state.clear()

    pLeft_state  = (bx > 0) ? &prev_block_states(bx-1, by & 1) : null
    // first_row: the first block row of the stripe being decoded (0 in a legacy blob), see the stripe edge rule
    pUpper_state = (by > first_row) ? &prev_block_states(bx, (by-1) & 1) : null
    pDiag_state  = (bx > 0 && by > first_row) ? &prev_block_states(bx-1, (by-1) & 1) : null
    pPred_state  = pLeft_state ? pLeft_state : pUpper_state

    log_astc_block& log_blk = log_blocks(bx, by & 7)
    log_blk.clear()

    // ------------------------
    // Active run replication
    // ------------------------
    if (cur_run_len > 0)
    {
      // previous block is left if available, else upper (run is always valid here)
      prev_log = (bx > 0) ? log_blocks(bx-1, by & 7)
                          : log_blocks(bx, (by-1) & 7)

      log_blk = prev_log
      emit_block(bx, by, log_blk)   // callback if used

      // Copy predictor metadata so future contexts match the stream's modeling
      pPrev_state = (bx > 0) ? pLeft_state : pUpper_state
      new_state.copy_from(*pPrev_state)  // every field is copied ...
      new_state.m_reused_full_cfg = true // ... except this one, which is always true for a RUN block

      cur_run_len--
      continue
    }

    // ------------------------
    // Decode per-block mode
    // ------------------------
    mode_index = dec.decode_sym(mode_model)

    switch (mode_index)
    {
      case cMODE_SOLID:
        decode_solid_block(dec, bx, by, log_blk, new_state, left/upper context...)
        emit_block(bx, by, log_blk)
        break

      case cMODE_RUN:
        // illegal for the first block of the level (or stripe): there is no block to repeat
        if (bx == 0 && by == first_row) fail()

        // run length n = the number of blocks to repeat, including this one
        cur_run_len = dec.decode_gamma(m_run_len_contexts)
        if (cur_run_len == 0) fail()                   // decode_gamma() found an invalid code

        if (cur_run_len > (num_blocks_x - bx)) fail()  // a run MUST end within the current block row

        // replicate previous block into current block
        prev_log = (bx > 0) ? log_blocks(bx-1, by & 7)
                            : log_blocks(bx, (by-1) & 7)

        log_blk = prev_log
        emit_block(bx, by, log_blk)

        pPrev_state = (bx > 0) ? pLeft_state : pUpper_state
        new_state.copy_from(*pPrev_state)  // every field is copied ...
        new_state.m_reused_full_cfg = true // ... except this one, which is always true for a RUN block

        cur_run_len--        // current block counts as first repeated block
        break

      case cMODE_REUSE_CFG_ENDPOINTS_LEFT:
      case cMODE_REUSE_CFG_ENDPOINTS_UP:
      case cMODE_REUSE_CFG_ENDPOINTS_DIAG:
      case cMODE_RAW:
        decode_non_solid_block(dec, bx, by, log_blk, new_state,
                               pLeft_state, pUpper_state, pDiag_state, pPred_state,
                               log_blocks ring buffer, global flags...)
        emit_block(bx, by, log_blk)
        break

      default:
        fail() // unreachable: mode_model has exactly 6 symbols
    }
  }

  assert(cur_run_len == 0) // runs do not cross scanlines (guaranteed by the run length check)

  // Hybrid profile: a read past the end of any side stream makes the level invalid (checked here once per
  // block row; checking at each read is equivalent).
  if (use_fast_decoding and any side stream overran) fail()
}

// End-of-level sync marker (see End of Level and Consumption Rules)
final = dec.get_bits(FINAL_SYNC_MARKER_BITS)
if (final != FINAL_SYNC_MARKER) fail()

// A stripe of a striped hybrid container must also have consumed each side stream sub-span exactly (see Stripes)
```

---

## Solid Block Decoding

Solid Block Decoding handles the case where an ASTC block represents a single constant color. In this mode, the decoder predicts an 8-bit RGBA color from the immediately preceding block (preferring the left neighbor if available, otherwise the upper neighbor; the first block of a level, block (0,0), or of a stripe has neither, so its predictor is zero in every channel). If the previous block was also solid, its solid color is used directly as the predictor; otherwise, the midpoint of the previous block’s first color endpoint pair is used. The arithmetic decoder then reconstructs the block’s color by decoding per-channel DPCM deltas relative to this predictor, with values wrapping modulo 256. If the texture has no alpha channel, the alpha value is forced to 255. The resulting 8-bit components are expanded to 16-bit form and stored in the logical block, and the predictor state is updated to reflect that a solid-color block was decoded, biasing future context modeling accordingly.

```pseudo
// Note "local" functions inherit local variables from the block decompression loop above
local function decode_solid_block()
{
  // Prefer left predictor, else upper, else none
  pPrev_log_blk = null
  if (bx != 0)
    pPrev_log_blk = &log_blocks(bx - 1, by & 7)
  else if (by != first_row)
    pPrev_log_blk = &log_blocks(bx, (by - 1) & 7)

  prev_solid_color[4] = { 0, 0, 0, 0 }

  if (pPrev_log_blk != null)
  {
    if (pPrev_log_blk->m_solid_color_flag_ldr)
    {
      prev_solid_color[0] = pPrev_log_blk->m_solid_color[0] >> 8
      prev_solid_color[1] = pPrev_log_blk->m_solid_color[1] >> 8
      prev_solid_color[2] = pPrev_log_blk->m_solid_color[2] >> 8
      prev_solid_color[3] = pPrev_log_blk->m_solid_color[3] >> 8
    }
    else
    {
      // Decode previous block's first CEM to 8-bit RGBA colors following the ASTC standard, use the halfway point as the predictor
      // (dequantize the endpoint ISE values to 8 bits, then the ASTC LDR CEM decode; see the main specification's SOLID Color Prediction).
      prev_l, prev_h = astc_helpers::decode_endpoints(
        pPrev_log_blk->m_color_endpoint_modes[0],
        pPrev_log_blk->m_endpoints,
        pPrev_log_blk->m_endpoint_ise_range)

      prev_solid_color[0] = (prev_l[0] + prev_h[0] + 1) >> 1
      prev_solid_color[1] = (prev_l[1] + prev_h[1] + 1) >> 1
      prev_solid_color[2] = (prev_l[2] + prev_h[2] + 1) >> 1
      prev_solid_color[3] = (prev_l[3] + prev_h[3] + 1) >> 1
    }
  }

  // Decode DPCM symbols, apply with wrapping
  r = (prev_solid_color[0] + dec.decode_sym(solid_color_dpcm_model[0])) & 0xFF
  g = (prev_solid_color[1] + dec.decode_sym(solid_color_dpcm_model[1])) & 0xFF
  b = (prev_solid_color[2] + dec.decode_sym(solid_color_dpcm_model[2])) & 0xFF

  a = 255
  if (has_alpha)
    a = (prev_solid_color[3] + dec.decode_sym(solid_color_dpcm_model[3])) & 0xFF

  log_blk.m_solid_color_flag_ldr = true
  log_blk.m_solid_color[0] = (uint16_t)(r | (r << 8))
  log_blk.m_solid_color[1] = (uint16_t)(g | (g << 8))
  log_blk.m_solid_color[2] = (uint16_t)(b | (b << 8))
  log_blk.m_solid_color[3] = (uint16_t)(a | (a << 8))

  // Bias the statistics towards using DCT (most common case).
  if (use_dct)
    new_state.m_used_weight_dct = true

  new_state.m_first_endpoint_uses_bc = true
  new_state.m_was_solid_color = true
  new_state.m_tm_index = -1
  new_state.m_base_cem_index = astc_helpers::CEM_LDR_RGB_DIRECT
  new_state.m_subset_index = 0
  new_state.m_ccs_index = 0
  new_state.m_grid_size = 0
  new_state.m_grid_aniso = 0
  new_state.m_reused_full_cfg = false
  new_state.m_used_part_hash = true   // bias to true
}
```

---

## Non-Solid Block Decoding

Non-Solid block decoding handles all ASTC blocks that are not encoded as a single constant color, including blocks that reuse configuration and/or endpoint data from neighboring blocks as well as fully specified blocks. In this mode, the decoder first determines whether the block can reuse a complete configuration (and possibly endpoints) from the left, upper, or upper-left neighbor, or whether it must decode a new configuration from the arithmetic stream. For newly decoded configurations, the decoder selects a trial mode using context-adaptive symbols, optionally applies base-plus-offset endpoint modes, and decodes a partition identifier if the block uses multiple partitions. 

Once the block’s configuration is established, color endpoints are reconstructed either directly or via DPCM prediction from a nearby block using reuse deltas, with optional blue-contraction decisions decoded per partition. Finally, the block’s weight grid is decoded, using either DCT-based reconstruction or weight DPCM depending on per-block decisions and global settings. Throughout this process, the decoder updates predictor state to reflect the decoded configuration, endpoint usage, and weight coding choices, ensuring that subsequent blocks are decoded with matching context models.

```pseudo
local function decode_non_solid_block()
{
  tm_index = 0
  actual_cem = 0

  // -------------------------------------------------------
  // 1. Handle full cfg+partition+endpoint reuse from neighbor
  //    (the cMODE_REUSE_CFG_ENDPOINTS_* modes)
  // -------------------------------------------------------
  if (mode_index != cMODE_RAW)
  {
    // 0 = left, 1 = upper, 2 = left-upper
    cfg_dx = 0
    cfg_dy = 0
    pCfg_state = null

    switch (mode_index)
    {
      case cMODE_REUSE_CFG_ENDPOINTS_LEFT:
        cfg_dx = -1
        pCfg_state = pLeft_state
        break
      case cMODE_REUSE_CFG_ENDPOINTS_UP:
        cfg_dx = 0
        cfg_dy = -1
        pCfg_state = pUpper_state
        break
      case cMODE_REUSE_CFG_ENDPOINTS_DIAG:
        cfg_dx = -1
        cfg_dy = -1
        pCfg_state = pDiag_state
        break
      default:
        fail()
    }

    if (((cfg_dx + bx) < 0) or ((cfg_dy + by) < first_row) or (pCfg_state == null))
      fail()

    if (pCfg_state->m_tm_index < 0)
      fail()

    cfg_log_blk = log_blocks(bx + cfg_dx, (by + cfg_dy) & 7)

    tm_index = pCfg_state->m_tm_index  // read by local decode_weights_for_block() below
    actual_cem = cfg_log_blk.m_color_endpoint_modes[0]

    // Copy full ASTC config fields from cfg_log_blk into log_blk
    for i = 0 to cfg_log_blk.m_num_partitions - 1:
      log_blk.m_color_endpoint_modes[i] = actual_cem

    log_blk.m_dual_plane = cfg_log_blk.m_dual_plane
    log_blk.m_color_component_selector = cfg_log_blk.m_color_component_selector
    log_blk.m_num_partitions = cfg_log_blk.m_num_partitions
    log_blk.m_partition_id = cfg_log_blk.m_partition_id
    log_blk.m_endpoint_ise_range = cfg_log_blk.m_endpoint_ise_range
    log_blk.m_weight_ise_range = cfg_log_blk.m_weight_ise_range
    log_blk.m_grid_width = cfg_log_blk.m_grid_width
    log_blk.m_grid_height = cfg_log_blk.m_grid_height

    // Copy endpoint payload (all endpoint values)
    total_endpoint_vals = astc_helpers::get_num_cem_values(actual_cem) * log_blk.m_num_partitions
    memcpy(log_blk.m_endpoints, cfg_log_blk.m_endpoints, total_endpoint_vals)

    // Copy predictor metadata from reused neighbor
    new_state.m_tm_index = pCfg_state->m_tm_index
    new_state.m_base_cem_index = pCfg_state->m_base_cem_index
    new_state.m_subset_index = pCfg_state->m_subset_index
    new_state.m_ccs_index = pCfg_state->m_ccs_index
    new_state.m_grid_size = pCfg_state->m_grid_size
    new_state.m_grid_aniso = pCfg_state->m_grid_aniso
    new_state.m_used_part_hash = pCfg_state->m_used_part_hash
    new_state.m_reused_full_cfg = true

    // Recompute blue contraction usage if the CEM supports it.
    // Otherwise m_first_endpoint_uses_bc remains false (from new_state.clear()); it is NOT copied from pCfg_state.
    actual_cem_supports_bc = astc_helpers::cem_supports_bc(actual_cem)
    if (actual_cem_supports_bc)
    {
      new_state.m_first_endpoint_uses_bc =
        astc_helpers::used_blue_contraction(actual_cem, log_blk.m_endpoints, log_blk.m_endpoint_ise_range)
    }

    // Endpoints are already present (copied), weights still need decoding.
    decode_weights_for_block()   // see below
    return
  }

  // -------------------------------------------------------
  // 2. RAW mode: may reuse only config, or decode full config
  // -------------------------------------------------------

  // This matches the reused_full_cfg_model_index logic:
  reused_full_cfg_model_index = 0
  if (pLeft_state != null) reused_full_cfg_model_index = pLeft_state->m_reused_full_cfg
  else reused_full_cfg_model_index = 1

  if (pUpper_state != null)
    reused_full_cfg_model_index |= (pUpper_state->m_reused_full_cfg ? 2 : 0)
  else
    reused_full_cfg_model_index |= 2

  config_reuse_index = dec.decode_sym(config_reuse_model[reused_full_cfg_model_index])

  if (config_reuse_index < cMaxConfigReuseNeighbors)
  {
    // config reuse from neighbor (0=left, 1=upper, 2=diag)
    cfg_dx = 0
    cfg_dy = 0
    pCfg_state = null

    switch (config_reuse_index)
    {
      case 0: cfg_dx = -1; pCfg_state = pLeft_state; break
      case 1: cfg_dx = 0; cfg_dy = -1; pCfg_state = pUpper_state; break
      case 2: cfg_dx = -1; cfg_dy = -1; pCfg_state = pDiag_state; break
      default: fail()
    }

    if (((cfg_dx + bx) < 0) or ((cfg_dy + by) < first_row) or (pCfg_state == null))
      fail()

    if (pCfg_state->m_tm_index < 0)
      fail()

    cfg_log_blk = log_blocks(bx + cfg_dx, (by + cfg_dy) & 7)

    tm_index = pCfg_state->m_tm_index
    log_blk.m_partition_id = cfg_log_blk.m_partition_id
    actual_cem = cfg_log_blk.m_color_endpoint_modes[0]

    new_state.m_tm_index = pCfg_state->m_tm_index
    new_state.m_base_cem_index = pCfg_state->m_base_cem_index
    new_state.m_subset_index = pCfg_state->m_subset_index
    new_state.m_ccs_index = pCfg_state->m_ccs_index
    new_state.m_grid_size = pCfg_state->m_grid_size
    new_state.m_grid_aniso = pCfg_state->m_grid_aniso
    new_state.m_used_part_hash = pCfg_state->m_used_part_hash
    new_state.m_reused_full_cfg = true

    // IMPORTANT: In this path, only tm_index + partition_id are reused here.
    // The remaining ASTC config fields are filled in from tm_index below.
  }
  else
  {
    // Decode full ASTC config (trial mode selection + optional partition decode)
    decode_full_astc_config()   // see below
    // Must set: tm_index, actual_cem, log_blk.m_partition_id (if needed),
    //           and update new_state.* fields as in the C++.
  }

  // -----------------------------------------
  // 3. Fill log_blk config fields from tm_index
  // -----------------------------------------
  tm = encoder_trial_modes[tm_index]

  // actual_cem already computed (may be base+ofs adjusted in full config path)
  // Set per-partition CEMs:
  for part_iter = 0 to tm.m_num_parts - 1:
    log_blk.m_color_endpoint_modes[part_iter] = actual_cem

  log_blk.m_num_partitions = tm.m_num_parts
  log_blk.m_dual_plane = (tm.m_ccs_index >= 0)
  if (log_blk.m_dual_plane)
    log_blk.m_color_component_selector = tm.m_ccs_index

  log_blk.m_weight_ise_range = tm.m_weight_ise_range
  log_blk.m_endpoint_ise_range = tm.m_endpoint_ise_range
  log_blk.m_grid_width = tm.m_grid_width
  log_blk.m_grid_height = tm.m_grid_height

  // -----------------------------
  // 4. Decode endpoints (raw/DPCM)
  // -----------------------------
  decode_endpoints_for_block() // (see below; sets log_blk.m_endpoints and new_state.m_first_endpoint_uses_bc)

  // -----------------------------
  // 5. Decode weights
  // -----------------------------
  decode_weights_for_block()   // (see below; sets log_blk.m_weights and new_state.m_used_weight_dct)
}
```

---

## `decode_full_astc_config()` function

`decode_full_astc_config()` decodes a complete ASTC block configuration from the arithmetic stream when the current block cannot reuse a prior configuration. It uses context-adaptive models derived from the predicted neighbor state (left preferred, otherwise upper) to decode grouped trial-mode descriptors (CEM class, subset count, dual-plane component selector, and grid shape categories), selects a specific trial mode from the resulting candidate set (optionally decoding a submode index), and records the chosen mode metadata into the per-block predictor state. 

If the selected mode is a DIRECT endpoint mode, the function may promote it to the corresponding BASE+OFFSET mode by decoding the `is_base_ofs` bit. For multi-partition modes, it then decodes the partition pattern identifier, choosing between direct truncated-binary decoding or reuse via a small hash table based on a contexted `use_part_hash` flag, and writes the resulting partition seed into `log_blk.m_partition_id`. The function establishes `tm_index`, `actual_cem`, and (when needed) the partition id; the caller uses these results to populate the remaining logical block configuration fields before decoding endpoints and weights.

The context of `cem_index_model[]` is `cem_to_ldrcem_index()` of the predictor's `m_base_cem_index`. That value is always either `CEM_LDR_RGB_DIRECT` (a solid block's state) or the CEM of a non-empty bucket (base+offset promotion isn't recorded in it), so `cem_to_ldrcem_index()` never reaches its default case. The 5 configuration symbols are decoded in the order CEM, subsets, CCS, grid size, grid anisotropy, each with its own model array and context, before any check: only then is the bucket looked up. `get_total_unique_patterns()` and `unique_pat_index_to_part_seed()` use the tables of the main specification's [Appendix 1](XUASTC-LDR-Specification#appendix-1-unique-2-3-subset-partition-pattern-index-to-astc-partition-10-bit-seed-index-tables).

The two partition hash tables (`part2_hash` for 2-partition and `part3_hash` for 3-partition modes, `PART_HASH_SIZE` = 64 entries each, all -1 at the start of the level or stripe) are only written when a unique pattern index is coded explicitly (`use_part_hash_flag == 0`), at `part_hash_index(unique_pat_index)`; a hash hit reads the entry selected by the decoded 64-symbol hash index. Configuration reuse (RAW config reuse, `REUSE_CFG_ENDPOINTS_*` and RUN) neither reads nor writes them.

```pseudo

function uint32_t cem_to_ldrcem_index(uint32_t cem)
{
	switch (cem)
	{
	case astc_helpers::CEM_LDR_LUM_DIRECT: return 0;
	case astc_helpers::CEM_LDR_LUM_ALPHA_DIRECT: return 1;
	case astc_helpers::CEM_LDR_RGB_BASE_SCALE: return 2;
	case astc_helpers::CEM_LDR_RGB_DIRECT: return 3;
	case astc_helpers::CEM_LDR_RGB_BASE_PLUS_OFFSET: return 4;
	case astc_helpers::CEM_LDR_RGB_BASE_SCALE_PLUS_TWO_A: return 5;
	case astc_helpers::CEM_LDR_RGBA_DIRECT: return 6;
	case astc_helpers::CEM_LDR_RGBA_BASE_PLUS_OFFSET: return 7;
	default:
		assert(0);
		break;
	}

	return 0;
}

function const uint_vec& get_tm_candidates(const grouped_trial_modes& grouped_enc_trial_modes,
	uint32_t cem_index, uint32_t subset_index, uint32_t ccs_index, uint32_t grid_size, uint32_t grid_aniso)
{
	assert(cem_index < OTM_NUM_CEMS);
	assert(subset_index < OTM_NUM_SUBSETS);
	assert(ccs_index < OTM_NUM_CCS);
	assert(grid_size < OTM_NUM_GRID_SIZES);
	assert(grid_aniso < OTM_NUM_GRID_ANISOS);

	const uint_vec& modes = grouped_enc_trial_modes.m_tm_groups[cem_index][subset_index][ccs_index][grid_size][grid_aniso];
        return modes;
}

function uint32_t get_total_unique_patterns(uint32_t astc_block_size_index, uint32_t num_parts)
{
    assert(astc_block_size_index < astc_helpers::NUM_ASTC_BLOCK_SIZES);
    assert((num_parts >= 2) && (num_parts <= 3));

    // Array defined in the main Zstd profile spec, Appendix 1 
    return g_total_unique_patterns[astc_block_size_index][num_parts - 2];
}

local function decode_full_astc_config()
{
  // ------------------------------------------
  // 1. Decode grouped “mode descriptors” (OTM)
  //    This selects a candidate list of trial modes (TM’s),
  //    then an optional submode index selects the final tm_index.
  // ------------------------------------------

  prev_cem_index = astc_helpers::CEM_LDR_RGB_DIRECT
  prev_subset_index = 0
  prev_ccs_index = 0
  prev_grid_size = 0
  prev_grid_aniso = 0

  if (pPred_state != null)
  {
    prev_cem_index = pPred_state->m_base_cem_index
    prev_subset_index = pPred_state->m_subset_index
    prev_ccs_index = pPred_state->m_ccs_index
    prev_grid_size = pPred_state->m_grid_size
    prev_grid_aniso = pPred_state->m_grid_aniso
  }

  // ldrcem_index is in 0..7 solely to select the context model cem_index_model[0..7];
  // the decoded cem_index is the raw ASTC CEM index in 0..13 (indexing the 14-entry OTM_NUM_CEMS axis,
  // 14 x 3 x 5 x 2 x 3 = 1,260 buckets in g_grouped_encoder_trial_modes and submode_models).
  ldrcem_index = cem_to_ldrcem_index(prev_cem_index)

  cem_index = dec.decode_sym(cem_index_model[ldrcem_index])
  subset_index = dec.decode_sym(subset_index_model[prev_subset_index])
  ccs_index = dec.decode_sym(ccs_index_model[prev_ccs_index])
  grid_size_index = dec.decode_sym(grid_size_model[prev_grid_size])
  grid_aniso_index = dec.decode_sym(grid_aniso_model[prev_grid_aniso])

  // Given a bucket ID, get the array of trial modes associated with it
  modes = get_tm_candidates(
            g_grouped_encoder_trial_modes[astc_block_size_index],
            cem_index, subset_index, ccs_index, grid_size_index, grid_aniso_index)

  submode_index = 0
  if (modes.size() > 1)
  {
    // Created lazily: the first time this bucket is used in the level (or stripe), with the bucket size as its
    // alphabet and faster_update. It then persists (and adapts) until the level (stripe) ends. Never primed.
    submode_model = submode_models[cem_index][subset_index][ccs_index][grid_size_index][grid_aniso_index]
    if (submode_model.get_num_data_syms() == 0)
      submode_model.init(modes.size_u32(), true)

    submode_index = dec.decode_sym(submode_model)
  }
  // modes.size() == 1: no symbol is decoded, the bucket's only trial mode is used.

  // An empty bucket (modes.size() == 0: a combination no trial mode of this block size has) is invalid.
  // (submode_index < modes.size() always holds otherwise, since the alphabet is the bucket size.)
  if (submode_index >= modes.size())
    fail()

  tm_index = modes[submode_index]

  // Update predictor state (this is the “base config” for future contexts)
  new_state.m_tm_index = tm_index
  new_state.m_base_cem_index = cem_index
  new_state.m_subset_index = subset_index
  new_state.m_ccs_index = ccs_index
  new_state.m_grid_size = grid_size_index
  new_state.m_grid_aniso = grid_aniso_index
  new_state.m_reused_full_cfg = false

  // ------------------------------------------
  // 2. Validate tm_index and determine actual_cem
  // ------------------------------------------

  if (tm_index >= encoder_trial_modes.size())
    fail()

  tm = encoder_trial_modes[tm_index]

  actual_cem = tm.m_cem

  // Optional base+offset promotion for DIRECT CEMs
  if ((tm.m_cem == astc_helpers::CEM_LDR_RGB_DIRECT) or (tm.m_cem == astc_helpers::CEM_LDR_RGBA_DIRECT))
  {
    is_base_ofs = dec.decode_bit(is_base_ofs_model)
    if (is_base_ofs)
    {
      if (actual_cem == astc_helpers::CEM_LDR_RGB_DIRECT)
        actual_cem = astc_helpers::CEM_LDR_RGB_BASE_PLUS_OFFSET
      else if (actual_cem == astc_helpers::CEM_LDR_RGBA_DIRECT)
        actual_cem = astc_helpers::CEM_LDR_RGBA_BASE_PLUS_OFFSET
    }
  }

  // ------------------------------------------
  // 3. Decode partition id (if needed)
  // ------------------------------------------

  if (tm.m_num_parts > 1)
  {
    total_unique_indices = get_total_unique_patterns(astc_block_size_index, tm.m_num_parts)

    // Context index based on whether left/upper used part hash
    use_part_model_index = 0
    if (pLeft_state != null) use_part_model_index = pLeft_state->m_used_part_hash
    else use_part_model_index = 1

    if (pUpper_state != null)
      use_part_model_index |= (pUpper_state->m_used_part_hash ? 2 : 0)
    else
      use_part_model_index |= 2

    pPart_hash = (tm.m_num_parts == 2) ? part2_hash : part3_hash

    use_part_hash_flag = dec.decode_bit(use_part_hash_model[use_part_model_index])

    unique_pat_index = 0
    if (!use_part_hash_flag)
    {
      unique_pat_index = dec.decode_truncated_binary(total_unique_indices)

      // Store into hash table
      pPart_hash[part_hash_index(unique_pat_index)] = unique_pat_index

      new_state.m_used_part_hash = false
    }
    else
    {
      hash_index = dec.decode_sym((tm.m_num_parts == 2) ? part2_hash_index_model : part3_hash_index_model)
      unique_pat_index = pPart_hash[hash_index]

      if ((int)unique_pat_index < 0)
        fail()

      new_state.m_used_part_hash = true
    }

    if (unique_pat_index >= get_total_unique_patterns(astc_block_size_index, tm.m_num_parts))
      fail()

    // See the arrays in main Zstd profile spec, Appendix 1, g_unique_to_seed_4x4_p2[] etc.
    log_blk.m_partition_id =
      unique_pat_index_to_part_seed(astc_block_size_index, tm.m_num_parts, unique_pat_index)
  }
  else
  {
    // bias to true
    new_state.m_used_part_hash = true
  }

  // NOTE: decode_full_astc_config() only establishes:
  // - tm_index
  // - actual_cem
  // - log_blk.m_partition_id (if tm.m_num_parts > 1)
  // - new_state fields shown above
  //
  // The caller fills the remaining log_blk ASTC config fields from tm_index,
  // then decodes endpoints and weights.
}
```

---

## `decode_endpoints_for_block()` function

This function reconstructs the color endpoint values for the current logical ASTC block after its configuration has been established (trial mode, endpoint ISE range, partition count, and actual CEM). It first decodes a flag selecting either direct endpoint coding or endpoint DPCM. In the direct path, it decodes each endpoint value for each partition from the appropriate arithmetic model for the current endpoint ISE range. In the DPCM path, it selects a predictor block using a decoded reuse-delta index, verifies the predictor is in-bounds and not a solid-color block, and (when the active CEM supports it) decodes per-partition blue-contraction usage using context derived from neighboring blocks. 

The predictor’s endpoints are then converted across CEM domains using [`convert_endpoints_across_cems()`](XUASTC-LDR-Endpoint-Conversion-for-DPCM-Prediction), and per-endpoint deltas are decoded and applied in the rank domain with modular wrapping before converting back to ISE values via the dequantization tables. Finally, when supported, the function updates the predictor state to record whether the decoded endpoints use blue contraction, which is used to condition subsequent context modeling.

```pseudo
local function decode_endpoints_for_block()
{
  // Preconditions (established by caller):
  // - tm_index is valid
  // - tm = encoder_trial_modes[tm_index]
  // - actual_cem has been determined (including optional base+ofs promotion)
  // - log_blk.m_num_partitions, log_blk.m_endpoint_ise_range, and log_blk.m_color_endpoint_modes[]
  //   have been set by the caller (or cfg+endpoint reuse path)
  //
  // Postconditions:
  // - log_blk.m_endpoints[] is filled in
  // - if astc_helpers::cem_supports_bc(actual_cem), then new_state.m_first_endpoint_uses_bc is updated

  tm = encoder_trial_modes[tm_index]

  actual_cem_supports_bc = astc_helpers::cem_supports_bc(actual_cem)

  total_endpoint_vals = astc_helpers::get_num_cem_values(actual_cem)

  used_dpcm_endpoints_flag = dec.decode_bit(use_dpcm_endpoints_model)

  if (!used_dpcm_endpoints_flag)
  {
    // Raw endpoint (no DPCM)
    raw_model = raw_endpoint_models[log_blk.m_endpoint_ise_range - astc_helpers::FIRST_VALID_ENDPOINT_ISE_RANGE]

    for (part_iter = 0; part_iter < tm.m_num_parts; part_iter++)
    {
      for (val_iter = 0; val_iter < total_endpoint_vals; val_iter++)
      {
        log_blk.m_endpoints[part_iter * total_endpoint_vals + val_iter] =
          (uint8_t)dec.decode_sym(raw_model)
      }
    }
  }
  else
  {
    // Endpoint DPCM

    num_endpoint_levels = astc_helpers::get_ise_levels(log_blk.m_endpoint_ise_range)
    endpoint_rank_to_ise = astc_helpers::g_dequant_tables.get_endpoint_tab(log_blk.m_endpoint_ise_range).m_rank_to_ISE
    endpoint_ise_to_rank = astc_helpers::g_dequant_tables.get_endpoint_tab(log_blk.m_endpoint_ise_range).m_ISE_to_rank

    reuse_delta_index = dec.decode_sym(endpoint_reuse_delta_model)

    reuse_bx = bx + basist::astc_6x6_hdr::g_reuse_xy_deltas[reuse_delta_index].m_x
    reuse_by = by + basist::astc_6x6_hdr::g_reuse_xy_deltas[reuse_delta_index].m_y

    // No "already decoded" check is needed: g_reuse_xy_deltas[] only points up, or left within the row.
    if ((reuse_bx < 0) or (reuse_by < first_row) or (reuse_bx >= num_blocks_x) or (reuse_by >= num_blocks_y))
      fail()

    pEndpoint_pred_log_blk = &log_blocks(reuse_bx, reuse_by & 7)

    if (pEndpoint_pred_log_blk->m_solid_color_flag_ldr)
      fail()

    // Determine context index for endpoints_use_bc_models[]
    bc_model_index = 0
    if (pLeft_state != null) bc_model_index = pLeft_state->m_first_endpoint_uses_bc
    else bc_model_index = 1

    if (pUpper_state != null)
      bc_model_index |= (pUpper_state->m_first_endpoint_uses_bc ? 2 : 0)
    else
      bc_model_index |= 2

    endpoints_use_bc[astc_helpers::MAX_PARTITIONS] = { false }

    // Symbol-order note: decode ALL subsets' blue-contraction bits BEFORE reading the first
    // DPCM endpoint residual below (implementations sharing reconstruction logic with Full Zstd
    // must collect all BC flags first rather than interleaving BC bits and residuals per subset).
    if (actual_cem_supports_bc)
    {
      for (part_iter = 0; part_iter < log_blk.m_num_partitions; part_iter++)
      {
        endpoints_use_bc[part_iter] = dec.decode_bit(endpoints_use_bc_models[bc_model_index])
      }
    }

    predicted_endpoints[astc_helpers::MAX_PARTITIONS][astc_helpers::MAX_CEM_ENDPOINT_VALS] = { 0 }

    for (part_iter = 0; part_iter < log_blk.m_num_partitions; part_iter++)
    {
      always_repack_flag = false
      blue_contraction_clamped_flag = false
      base_ofs_clamped_flag = false

      // Convert predictor endpoints across CEM domains (mini-CEM encoder).
      conv_status = convert_endpoints_across_cems(
        pEndpoint_pred_log_blk->m_color_endpoint_modes[0],
        pEndpoint_pred_log_blk->m_endpoint_ise_range,
        pEndpoint_pred_log_blk->m_endpoints,
        log_blk.m_color_endpoint_modes[0],
        log_blk.m_endpoint_ise_range,
        predicted_endpoints[part_iter],
        always_repack_flag,
        endpoints_use_bc[part_iter],
        false, // auto_disable_blue_contraction_if_clamped
        blue_contraction_clamped_flag,
        base_ofs_clamped_flag)

      if (!conv_status)
        fail()
    }

    // Apply decoded DPCM values to CEM/BISE encoded endpoint values
    dpcm_model = dpcm_endpoint_models[log_blk.m_endpoint_ise_range - astc_helpers::FIRST_VALID_ENDPOINT_ISE_RANGE]

    for (part_iter = 0; part_iter < tm.m_num_parts; part_iter++)
    {
      for (val_iter = 0; val_iter < total_endpoint_vals; val_iter++)
      {
        endpoint_idx = part_iter * total_endpoint_vals + val_iter

        delta = (uint8_t)dec.decode_sym(dpcm_model)

        e_val =
          (delta + endpoint_ise_to_rank[predicted_endpoints[part_iter][val_iter]]) % num_endpoint_levels

        log_blk.m_endpoints[endpoint_idx] = endpoint_rank_to_ise[e_val]
      }
    }
  }

  // When actual_cem_supports_bc is false, new_state.m_first_endpoint_uses_bc remains false (from new_state.clear()).
  if (actual_cem_supports_bc)
  {
    new_state.m_first_endpoint_uses_bc =
      astc_helpers::used_blue_contraction(actual_cem, log_blk.m_endpoints, log_blk.m_endpoint_ise_range)
  }
}
```

---

## decode_weights_for_block() function

`decode_weights_for_block()` reconstructs the block’s weight grid after the block configuration and endpoints are known. It determines the number of weight planes (one for single-plane blocks, two for dual-plane blocks) and the total number of weights from the block’s grid dimensions, then—if the global `use_dct` flag is set—decodes a per-block `block_used_dct` decision using context derived from neighboring blocks. If DCT is selected, the decoder reads a DC symbol using the appropriate mean model (chosen by the number of DC levels for the current weight ISE range), then decodes a sequence of run-length/coefficients in zigzag order until an end-of-block symbol is reached; these symbols are passed to [`grid_dct.decode_block_weights()`](XUASTC-LDR-Weight-Grid-DCT) to perform the IDCT reconstruction of the weight grid for each plane. 

If DCT is not used, the decoder performs weight DPCM: it decodes per-weight residuals from the arithmetic model for the current weight ISE range, accumulates them modulo the number of weight levels, and maps the resulting ranks back to ISE values using the ASTC dequantization tables. The function stores the final weights into `log_blk.m_weights` and updates predictor state to reflect whether DCT was used, ensuring consistent context modeling for subsequent blocks.

Entropy coding details (the DCT dequantization and IDCT are specified in [Weight Grid DCT](XUASTC-LDR-Weight-Grid-DCT)):

- **DC levels:** `get_num_weight_dc_levels(weight_ise_range)` is 9 (`DCT_MEAN_LEVELS0`) if the weight ISE range has at most 8 levels (`weight_ise_range <= BISE_8_LEVELS`), else 33 (`DCT_MEAN_LEVELS1`). It selects `weight_mean_models[0]`/`[1]` (full arithmetic) or `mean0_bits`/`mean1_bytes` (hybrid). Encoders MUST write DC symbols `< num_dc_levels`.
- **Per plane:** each plane (plane 0 first) codes its own DC symbol, then its AC (run, sign, magnitude) triples, then usually an EOB. The DCT `block_used_dct` flag is coded once per block, before the planes.
- **Runs:** a run symbol r in [0, 63] skips r zero coefficients: the coefficient lands at zigzag position `cur_zig_ofs + r`, which MUST be < `total_weights` (else the level is invalid). Run symbol 64 (`DCT_RUN_LEN_EOB_SYM_INDEX`) ends the plane. **No EOB is coded when the last coded coefficient lands on the last zigzag position** (`total_weights - 1`): the loop ends because `cur_zig_ofs == total_weights`. A plane may consist of just a DC symbol and an EOB. In the hybrid profile a run byte of 65..255 always makes `cur_zig_ofs >= total_weights` (at most 64 weights), so it's rejected by the same rule.
- **Order within a coefficient:** run, then sign, then magnitude. Full arithmetic: the sign is a raw bit read with [`get_bit()`](XUASTC-LDR-Range-Coding#decode-single-bit-get_bit) (1 = negative), the magnitude is `decode_sym(dct_coeff_mag) + 1` (1..255). Hybrid: the sign is the next `sign_bits` bit, the magnitude the next `coeff_bytes` byte + 1.
- **Weight DPCM:** each plane restarts its prediction at `num_weight_levels / 2` (rank domain); each residual r gives `w = (prev_w + r) mod num_weight_levels`. Encoders MUST write residuals `< num_weight_levels` (in the full arithmetic profile this always holds: the model's alphabet is the level count). Weights are stored interleaved: `m_weights[plane + weight_iter * total_planes]`. There's no prediction across blocks or planes.

```pseudo
local function decode_weights_for_block()
{
  // Preconditions (established by caller):
  // - tm_index is valid
  // - tm = encoder_trial_modes[tm_index]
  // - log_blk.m_grid_width, log_blk.m_grid_height
  // - log_blk.m_weight_ise_range
  // - log_blk.m_dual_plane (and selector if dual plane)
  // - use_fast_decoding is true only in the hybrid profile (cHybridArithZStd). In full arithmetic profile (cFullArith) it is false.
  //
  // Postconditions:
  // - log_blk.m_weights[] is filled in (all planes)
  // - new_state.m_used_weight_dct is updated (if global use_dct is enabled)

  tm = encoder_trial_modes[tm_index]

  total_planes  = (tm.m_ccs_index >= 0) ? 2 : 1
  total_weights = tm.m_grid_width * tm.m_grid_height

  // -----------------------------
  // Decide if this block uses DCT
  // -----------------------------
  use_dct_model_index = 0
  if (use_dct)
  {
    if (pLeft_state != null)
      use_dct_model_index = pLeft_state->m_used_weight_dct
    else
      use_dct_model_index = 1

    if (pUpper_state != null)
      use_dct_model_index |= (pUpper_state->m_used_weight_dct ? 2 : 0)
    else
      use_dct_model_index |= 2
  }

  block_used_dct = false
  if (use_dct) // mipmap global flag read from system header
    block_used_dct = dec.decode_bit(use_dct_model[use_dct_model_index])
  
  // ============================================================
  // Hybrid profile (use_fast_decoding == true)
  // ============================================================
  if (use_fast_decoding)
  {
    // Hybrid profile note:
    // The mean*, run, coeff, sign, and weight*_bits/bytes sections are each decoded
    // as independent, monotonically advancing bit/byte streams with a single global
    // read cursor per section. These cursors are NOT reset per block or per plane.
    // Symbols are consumed strictly in raster block order, then by plane, then by
    // weight (or zigzag position for DCT), exactly matching the nested decoding loops. 

    if (block_used_dct)
    {
      new_state.m_used_weight_dct = true

      num_dc_levels = grid_weight_dct::get_num_weight_dc_levels(
                        log_blk.m_weight_ise_range)
      syms.m_num_dc_levels = num_dc_levels

      for (plane_iter = 0; plane_iter < total_planes; plane_iter++)
      {
        syms.m_coeffs.resize(0)

        // DC symbol from external sections:
        // - 33-level DC: 8-bit from mean1_bytes
        // -  9-level DC: 4-bit from mean0_bits
        if (num_dc_levels == DCT_MEAN_LEVELS1)
          syms.m_dc_sym = mean1_bytes.get_bits8()
        else
          syms.m_dc_sym = mean0_bits.get_bits4()

        cur_zig_ofs = 1

        while (cur_zig_ofs < total_weights)
        {
          run_len = run_bytes.get_bits8()
          if (run_len == DCT_RUN_LEN_EOB_SYM_INDEX)
            break

          cur_zig_ofs += run_len
          if (cur_zig_ofs >= total_weights)
            fail()

          sign  = sign_bits.get_bits1()
          coeff = coeff_bytes.get_bits8() + 1
          if (sign)
            coeff = -coeff

          syms.m_coeffs.push_back(
            dct_syms::coeff(run_len, coeff))

          cur_zig_ofs++
        }

        // weight grid IDCT
        if (!grid_dct.decode_block_weights(
              dct_q, plane_iter, log_blk, &syms))
          fail()
      }
    }
    else
    {
      // Weight grid DPCM (hybrid)
      num_weight_levels  =
        astc_helpers::get_ise_levels(log_blk.m_weight_ise_range)

      weight_rank_to_ise =
        astc_helpers::g_dequant_tables
          .get_weight_tab(log_blk.m_weight_ise_range)
          .m_rank_to_ISE

      for (plane_iter = 0; plane_iter < total_planes; plane_iter++)
      {
        prev_w = num_weight_levels / 2

        for (weight_iter = 0; weight_iter < total_weights; weight_iter++)
        {
          if (num_weight_levels <= 4)
            r = weight2_bits.get_bits2()
          else if (num_weight_levels <= 8)
            r = weight3_bits.get_bits4()
          else if (num_weight_levels <= 16)
            r = weight4_bits.get_bits4()
          else
            r = weight8_bytes.get_bits8()

          w = (prev_w + r) % num_weight_levels
          prev_w = w

          log_blk.m_weights[
            plane_iter + weight_iter * total_planes] =
              (uint8_t)weight_rank_to_ise[w]
        }
      }
    }

    return
  }

  // ============================================================
  // Pure arithmetic profile (use_fast_decoding == false)
  // ============================================================
  if (block_used_dct)
  {
    new_state.m_used_weight_dct = true

    num_dc_levels =
      grid_weight_dct::get_num_weight_dc_levels(
        log_blk.m_weight_ise_range)

    syms.m_num_dc_levels = num_dc_levels

    for (plane_iter = 0; plane_iter < total_planes; plane_iter++)
    {
      syms.m_coeffs.resize(0)

      syms.m_dc_sym =
        dec.decode_sym(
          weight_mean_models[
            (num_dc_levels == DCT_MEAN_LEVELS1) ? 1 : 0])

      cur_zig_ofs = 1

      while (cur_zig_ofs < total_weights)
      {
        run_len = dec.decode_sym(dct_run_len_model)
        if (run_len == DCT_RUN_LEN_EOB_SYM_INDEX)
          break

        cur_zig_ofs += run_len
        if (cur_zig_ofs >= total_weights)
          fail()

        sign  = dec.get_bit()
        coeff = dec.decode_sym(dct_coeff_mag) + 1
        if (sign)
          coeff = -coeff

        syms.m_coeffs.push_back(
          dct_syms::coeff(run_len, coeff))

        cur_zig_ofs++
      }

      // weight grid IDCT
      if (!grid_dct.decode_block_weights(
            dct_q, plane_iter, log_blk, &syms))
        fail()
    }
  }
  else
  {
    // Weight grid DPCM (pure arithmetic)
    num_weight_levels =
      astc_helpers::get_ise_levels(log_blk.m_weight_ise_range)

    weight_rank_to_ise =
      astc_helpers::g_dequant_tables
        .get_weight_tab(log_blk.m_weight_ise_range)
        .m_rank_to_ISE

    for (plane_iter = 0; plane_iter < total_planes; plane_iter++)
    {
      prev_w = num_weight_levels / 2

      for (weight_iter = 0; weight_iter < total_weights; weight_iter++)
      {
        r = dec.decode_sym(
              raw_weight_models[
                log_blk.m_weight_ise_range -
                astc_helpers::FIRST_VALID_WEIGHT_ISE_RANGE])

        w = (prev_w + r) % num_weight_levels
        prev_w = w

        log_blk.m_weights[
          plane_iter + weight_iter * total_planes] =
            (uint8_t)weight_rank_to_ise[w]
      }
    }
  }
}
```

---

# End of Level and Consumption Rules

- After the last block of the level (or stripe), the arithmetic section MUST hold the 8-bit final sync marker `0xAF` (`FINAL_SYNC_MARKER`), read with `dec.get_bits(8)`. A mismatch makes the level invalid. Nothing is read after it.
- The arithmetic section ends with the range coder's flush (padded to at least 5 bytes). Encoders MUST NOT write bytes after the flush. This is an encoder rule: the flush length isn't defined for decoders, so a decoder can't detect such bytes and isn't required to. The range decoder reads zero bytes past the section's end as needed (see [Renormalization](XUASTC-LDR-Range-Coding#renormalization-renorm)); that is not an error.
- **Hybrid side streams:** reading past the end of any of the 9 side streams makes the level invalid. Encoders MUST write exactly the values the decoder reads, so every side stream is consumed exactly; in a legacy hybrid blob a stream with unread bytes isn't invalid, and decoders aren't required to detect them. Padding bits in the last byte of a packed stream (or, in a striped container, of a stripe's sub-span) MUST be written as 0 and carry no meaning. In a striped hybrid container (syntax 4) each stripe's sub-span of each side stream MUST be consumed exactly, and unread bytes make the level invalid (see [Stripes](XUASTC-LDR-Stripes#validation)).
- Bytes after the last section of a legacy hybrid blob are ignored (see [Profile Header - Hybrid](#profile-header---hybrid)).

# Error Conditions

A level is invalid, and a decoder MUST fail (never crash), if any of the following holds.

**Level layout**
1. Full arithmetic: the level has fewer than 1 + 5 bytes.
2. Hybrid: the level is shorter than the 45 byte header; `m_arith_bytes_len < 5`; or 45 + the sum of the 10 section lengths exceeds the level size.
3. Hybrid: a Zstd section breaks the [Zstd section rules](XUASTC-LDR-Specification#section-and-bit-reading-rules) (invalid frame, missing declared `Frame_Content_Size`, external dictionary requirement, content size > `INT32_MAX`, trailing XXH64 checksum mismatch, or doesn't decompress to exactly its declared content size), or the [size bound](XUASTC-LDR-Specification#zstd-side-section-content-sizes-and-size-bound) (`num_blocks × 576`) is exceeded.

**System Header**
4. Stream version (header marker) != 1; block size index >= 14; width or height 0; `use_dct` with a Q field of 0 or > 200.

**Blocks**
5. RUN at the first block of the level or stripe; a RUN length of 0 (an invalid gamma code); a RUN length > `num_blocks_x - bx` (a run past the end of the block row).
6. `REUSE_CFG_ENDPOINTS_LEFT/UP/DIAG`, or RAW configuration reuse 0/1/2, whose neighbor (left, upper, upper-left) is unavailable (`bx == 0` for left and diagonal, the first block row of the level or stripe for upper and diagonal), or whose neighbor is a solid block (`m_tm_index < 0`). Run blocks copy their source's state, so a run of solid blocks is a solid neighbor too.
7. A new configuration whose (CEM, subsets, CCS, grid size, grid anisotropy) bucket is empty for the level's block size.
8. A partition hash hit on an empty hash entry (-1); a unique partition pattern index >= the block size's unique pattern count (explicit or from the hash).
9. Endpoint DPCM whose reuse delta points outside the image horizontally or above the first block row of the level or stripe; whose predictor block is a solid block; or whose [cross-CEM endpoint conversion](XUASTC-LDR-Endpoint-Conversion-for-DPCM-Prediction) fails.
10. A DCT run that reaches or passes `total_weights`; a DCT plane that the [Weight Grid DCT](XUASTC-LDR-Weight-Grid-DCT) decoder can't reconstruct.
11. Hybrid: a read past the end of any side stream.
12. A final sync marker != `0xAF`.
13. Striped containers: everything in [Stripes - Validation](XUASTC-LDR-Stripes#validation) (including exact side stream consumption and the stripe edge rule).
14. Striped hybrid containers: unread side stream bytes in a stripe's sub-span (see [End of Level and Consumption Rules](#end-of-level-and-consumption-rules)).

The block mode symbol, CEM/subset/CCS/grid symbols, configuration reuse symbol, endpoint symbols and full arithmetic weight symbols can't be out of range: each model's alphabet is exactly the valid range.

# Reference Implementation Notes (Informative)

- **Hybrid DC symbols and weight DPCM residuals:** encoders MUST write hybrid `mean0_bits` values in `0..8`, `mean1_bytes` values in `0..32`, and weight DPCM residuals `< num_weight_levels`. Neither the C++ transcoder nor the Rust decoder (`xuastc-dec`) rejects out-of-range values in those side streams: out-of-range DC symbols clamp to `[0, 64]` after IDCT, and out-of-range weight DPCM residuals wrap modulo `num_weight_levels`. Out-of-range `run_bytes` values *are* rejected by both (Error #10).
- **Hybrid Zstd side sections:** see the Zstd side-section notes in [XUASTC LDR Specification - Reference Implementation Notes](XUASTC-LDR-Specification#reference-implementation-notes-informative) for C++, Rust, and C# Zstd-frame and 32-bit budget tolerances.
