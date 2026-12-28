# XUASTC LDR - log_astc_block Structure
Copyright (C) 2025-2026 Binomial LLC. All rights reserved except as granted under the [Apache 2.0 LICENSE](https://github.com/BinomialLLC/basis_universal/blob/master/LICENSE). If you modify the Basis Universal source code, specifications, or wiki documents and redistribute the files, you must cause any modified files to carry prominent notices stating that you changed the files (see Apache 2.0 §4(b)).

# Introduction

This document provides a minimal specification for the [`log_astc_block` structure](https://github.com/BinomialLLC/basis_universal/blob/master/transcoder/basisu_astc_helpers.h) and associated ASTC specific constants, which represents the logical (decoded) form of a physical 128-bit [ASTC (Adaptive Scalable Texture Compression)](https://wikis.khronos.org/opengl/ASTC_Texture_Compression) block. The `log_astc_block` is heavily used in XUASTC LDR decoding within the Basis Universal library, losslessly abstracting an ASTC block's configuration, endpoints, weights, and partitions for efficient transcoding and decompression.

At a high level, `log_astc_block` parses or holds the decoded components extracted from physical ASTC blocks: flags for errors or solid colors, weight grid dimensions, mode flags (e.g., dual-plane), weight and endpoint quantization ranges (ISE/BISE), partition details, per-partition Color Endpoint Mode (CEM) indices, weight grid values, and CEM encoded endpoint values. It interacts with packing/unpacking routines (e.g., `pack_astc_block`, `unpack_block`) to convert between physical (bitstream) and logical forms. 

This spec covers only this structure, its members, and directly associated constants/enums. Refer to the full [Khronos ASTC specification](https://registry.khronos.org/DataFormat/specs/1.4/dataformat.1.4.html#ASTC) for broader format details. This spec is structured with constants/limits first, followed by enums, then the structure with field descriptions.

Also see [ASTC Physical Packing Guide](ASTC-Physical-Packing-Guide) and [ASTC LDR Decode Notes](ASTC-LDR-Decode-Notes) for self-contained bit-level physical block packing layouts, canonical BISE tables, known Khronos ASTC spec pitfalls, and unpacker validation rules.

## Constants and Limits
These define bounds and limits for the logical block, ensuring valid configurations during decoding/packing. They control grid sizes, partitions, weights, endpoints, and ISE ranges, preventing overflows or invalid states.

* `MIN_GRID_DIM`: 2 (minimum dimension of a block's weight grid).
* `MIN_BLOCK_DIM`: 4 (minimum texel block dimension).
* `MAX_BLOCK_DIM`: 12 (maximum texel block dimension).
* `MAX_BLOCK_PIXELS`: 144 (maximum texels per block, 12x12).
* `MAX_GRID_WEIGHTS`: 64 (maximum weight grid values per block).
* `MAX_CEM_ENDPOINT_VALS`: 8 (maximum endpoint ISE values to encode any CEM, minimum 2).
* `NUM_MODE0_ENDPOINTS`: 2 (LDR endpoints for CEM 0).
* `NUM_MODE4_ENDPOINTS`: 4 (LDR endpoints for CEM 4).
* `NUM_MODE6_ENDPOINTS`: 4 (LDR RGB endpoints for CEM 6).
* `NUM_MODE7_ENDPOINTS`: 4 (HDR-specific endpoints for CEM 7).
* `NUM_MODE8_ENDPOINTS`: 6 (LDR RGB endpoints for CEM 8).
* `NUM_MODE9_ENDPOINTS`: 6 (LDR RGB endpoints for CEM 9).
* `NUM_MODE10_ENDPOINTS`: 6 (LDR RGB endpoints for CEM 10).
* `NUM_MODE11_ENDPOINTS`: 6 (HDR-specific endpoints for CEM 11).
* `NUM_MODE12_ENDPOINTS`: 8 (LDR RGBA endpoints for CEM 12).
* `NUM_MODE13_ENDPOINTS`: 8 (LDR RGBA endpoints for CEM 13).
* `MAX_WEIGHTS`: 32 (maximum # of weights or "selector" ISE values for the least quantized weight ISE range).
* `MAX_WEIGHT_INTERPOLANT_VALUE`: 64 (weight interpolant range [0,64]).
* `NUM_ASTC_BLOCK_SIZES`: 14 (unique 2D block dimensions supported by ASTC).
* `MAX_PARTITIONS`: 4 (maximum partitions/subsets in single-plane mode).
* `MAX_DUAL_PLANE_PARTITIONS`: 3 (maximum partitions/subsets in dual-plane mode).
* `NUM_PARTITION_PATTERNS`: 1024 (total partition pattern seeds, 10-bits).
* `MAX_ENDPOINT_VALS`: 18 (maximum endpoint ISE values per block across all 1–4 subsets per Khronos ASTC §23.24 *Illegal Encodings*; any combination requiring > 18 values, such as 3×8 or 4×6 = 24, is an illegal ASTC block).
* `FIRST_VALID_ENDPOINT_ISE_RANGE`: 4 (start of valid BISE ranges for endpoints).
* `LAST_VALID_ENDPOINT_ISE_RANGE`: 20 (end of valid BISE ranges for endpoints).
* `TOTAL_ENDPOINT_ISE_RANGES`: 17 (total valid endpoint BISE ranges).
* `FIRST_VALID_WEIGHT_ISE_RANGE`: 0 (start of valid BISE ranges for weights).
* `LAST_VALID_WEIGHT_ISE_RANGE`: 11 (end of valid BISE ranges for weights).
* `TOTAL_WEIGHT_ISE_RANGES`: 12 (total valid weight BISE ranges).
* `TOTAL_ISE_RANGES`: 21 (total BISE ranges across endpoints/weights).

## `log_astc_block` Structure
This structure holds the logical decoded state of an ASTC block, used for unpacking from physical bitstream or packing to it. It abstracts configuration for LDR decoding (integer endpoints/weights) while supporting HDR flags/values. Fields are validated during pack/unpack; invalid configs set error flag.

* `m_error_flag`: bool, indicates invalid block configuration (e.g., illegal encoding, overflow); set during physical block unpacking if decoding fails.
* `m_solid_color_flag_ldr`: bool, true for LDR void-extent/solid color block (uniform color, no weights/endpoints).
* `m_solid_color_flag_hdr`: bool, true for HDR void-extent/solid color block (uniform FP16 color).
* `m_user_mode`: uint8_t, a user-defined value; not interpreted by `astc_helpers` and not used by XUASTC LDR.
* `m_solid_color[4]`: array of uint16_t (size 4), solid color values in RGBA order (LDR: each 8-bit value v stored as `v | (v << 8)`; HDR: FP16). It is a union with `m_weights[]`: it occupies the same storage as `m_weights[0..7]`, so it is meaningful only for solid (void-extent) blocks.

These members are only valid if the block is not an error block and not solid color (void-extent):

* `m_grid_width`: uint8_t, weight grid width (2-12; note not texel block dimension).
* `m_grid_height`: uint8_t, weight grid height (2-12; note not texel block dimension).
* `m_dual_plane`: bool, true if dual-plane mode (two weight grids; max 3 partitions).
* `m_weight_ise_range`: uint8_t, BISE range for weights (0-11).
* `m_endpoint_ise_range`: uint8_t, BISE range for endpoints (4-20; inferred from config/remaining bits during physical block decoding/encoding).
* `m_color_component_selector`: uint8_t, CCS enum (0-3) for dual-plane channel selection.
* `m_num_partitions`: uint8_t, number of subsets/partitions (1-4; 1-3 if dual-plane).
* `m_uses_suboptimal_cem_encoding`: bool, true if a multi-subset block uses the multi-CEM header encoding although all its CEMs are equal. Physical block unpacking sets it; `pack_astc_block()` honors it; it must be false when `m_num_partitions == 1`. It is always false in XUASTC LDR logical blocks.
* `m_partition_id`: uint16_t, 10-bit seed for partition pattern (0 if 1 partition).
* `m_color_endpoint_modes[MAX_PARTITIONS]`: array of uint8_t (size MAX_PARTITIONS=4), CEM enum per partition. (Note for XUASTC LDR only: all CEM values must be the same for all subsets.)
* `m_weights[MAX_GRID_WEIGHTS]`: array of uint8_t (size MAX_GRID_WEIGHTS=64), ISE weight grid values in raster order with the planes interleaved: the weight for grid position (x, y) and plane p is at index `(y * m_grid_width + x) * num_planes + p`, where num_planes is 2 if `m_dual_plane`, else 1. Plane 1 holds the weights of the channel selected by `m_color_component_selector`.
* `m_endpoints[MAX_ENDPOINT_VALS]`: array of uint8_t (size MAX_ENDPOINT_VALS=18, the Khronos ASTC maximum across all 1–4 subsets per §23.24 *Illegal Encodings*), ISE endpoint values. The subsets are stored back to back, each in its CEM's ASTC value order v0, v1, ... (`get_num_cem_values(cem)` values). In XUASTC LDR all subsets share one CEM, so subset p starts at index `p * get_num_cem_values(cem)`. For the direct CEMs the order is low/high per channel: L0 H0 for luminance, then A0 A1 for luminance+alpha; RL RH GL GH BL BH for RGB, then AL AH for RGBA. For base+scale it is R G B scale (then A0 A1 for CEM 10). For base+offset it is the bit-transferred pairs v0 v1 (R), v2 v3 (G), v4 v5 (B) (then v6 v7 for alpha).

`m_weights[]` and `m_endpoints[]` hold ISE symbols (the values as ASTC's integer sequence encoding codes them, in ISE order), not ranks and not unquantized values. Entries past the block's value counts are unused.

## The Logical Blocks XUASTC LDR Decoders Produce

The [XUASTC LDR decoders](XUASTC-LDR-Specification#block-decoding) only ever produce two kinds of logical blocks:

* **SOLID (LDR void-extent) blocks:** `m_solid_color_flag_ldr` = true, `m_solid_color[]` set as described above, every other field 0.
* **Normal blocks:** every configuration field comes from one entry of the [configuration table](XUASTC-LDR-Specification#appendix-2-encoded-xuastc-ldr-configuration-table) (plus the base+offset variant of CEM 8/12) and the partition seed tables: 1-3 subsets, all subsets using the same LDR CEM (0, 4, 6, 8, 9, 10, 12 or 13), `m_partition_id` = 0 for 1 subset, dual plane only with 1 subset, `m_color_component_selector` = 0 unless dual plane, grid dimensions <= the block dimensions, and every endpoint and weight value within its ISE range.

`m_error_flag`, `m_solid_color_flag_hdr` and `m_uses_suboptimal_cem_encoding` are always false and `m_user_mode` is 0. ASTC HDR blocks (an HDR void-extent block or any HDR CEM) are invalid in XUASTC LDR, so an XUASTC LDR decoder never produces one.

## Packing to a Physical ASTC Block

A logical block maps one to one onto a 128-bit physical ASTC block, as specified by the [Khronos Data Format Specification, ASTC chapter](https://registry.khronos.org/DataFormat/specs/1.3/dataformat.1.3.html#ASTC) (section numbers below are from v1.3); this page doesn't restate those rules:

* SOLID blocks are packed as LDR void-extent blocks (23.23 Void-Extent Blocks), with the four 13-bit extent coordinates all 1s ("no extent") and the four 16-bit color values from `m_solid_color[]` (each 8-bit value v as `v | (v << 8)`).
* Other blocks: the 11-bit block mode encodes the weight grid dimensions, `m_weight_ise_range` and `m_dual_plane` (23.10 Block mode); then the partition count - 1; then, for 1 subset, the 4-bit CEM, or for 2-3 subsets the 10-bit `m_partition_id` and the CEM field in its "all partitions use the same CEM" form (23.11 Color Endpoint Mode); the endpoint values follow, ISE coded (23.12 Integer Sequence Encoding); the weights are ISE coded (bit-reversed) from bit 127 downwards (23.16 Weight Decoding), with the dual plane's 2-bit color component selector just below them (23.20 Dual-Plane Decoding).
* **`extra_cem_bits == 0` invariant & general Khronos high-bit order:** On **100% of valid XUASTC LDR blocks, `extra_cem_bits` is ALWAYS `0` for two independent reasons**: (1) dual-plane mode only occurs on 1-partition blocks, and (2) XUASTC LDR only emits homogeneous CEMs where `(cem_field & 3) == 0` on 2- and 3-partition blocks (`m_uses_suboptimal_cem_encoding == false`). General Khronos ASTC unpackers supporting arbitrary heterogeneous multi-CEM / dual-plane blocks must note the Khronos high-bit order: **`extra_cem_bits` sits immediately below the weight bits** (`bits[128 - weight_bits - extra_cem_bits .. 128 - weight_bits - 1]`), and the 2-bit **`CCS` sits immediately below `extra_cem_bits`** (`bits[128 - weight_bits - extra_cem_bits - 2 .. 128 - weight_bits - extra_cem_bits - 1]`), neither bit-reversed, with `ep_start + weight_bits + extra_cem_bits + ccs_bits <= 128` verified before subtracting from 128.
* The physical block doesn't store `m_endpoint_ise_range`: ASTC derives it from the bits left for the endpoints (23.11, 23.22 Data Size Determination). Every XUASTC LDR configuration's endpoint ISE range is exactly that range, so packing never fails and unpacking the physical block gives back the same logical block.
* Note that XUASTC LDR's own raw-bits coding of endpoint values ([direct BISE decoding](XUASTC-LDR-Specification#step-5---endpoint-decoding-direct-vs-dpcm)) puts all trit/quint codes first; that order is only used inside the XUASTC LDR stream. Physical ASTC blocks use ASTC's interleaved ISE layout (23.12).

## Reference Implementation Notes (Informative)

In the C++ reference codebase, [`basisu_astc_helpers.h`](https://github.com/BinomialLLC/basis_universal/blob/master/transcoder/basisu_astc_helpers.h) provides both `pack_astc_block()` (general, validating) and `pack_astc_block_xuastc_ldr()` (a streamlined packer with identical output for the logical blocks XUASTC LDR decoders produce).



