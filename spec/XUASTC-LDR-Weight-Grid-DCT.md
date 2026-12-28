# XUASTC LDR - Weight Grid DCT
Copyright (C) 2025-2026 Binomial LLC. All rights reserved except as granted under the [Apache 2.0 LICENSE](https://github.com/BinomialLLC/basis_universal/blob/master/LICENSE). If you modify the Basis Universal source code, specifications, or wiki documents and redistribute the files, you must cause any modified files to carry prominent notices stating that you changed the files (see Apache 2.0 §4(b)).

# Table of Contents

- [Intro](#intro)
- [Weight Decoding](#weight-decoding)
- [Zigzag Order Generation - All Profiles](#zigzag-order-generation-all-profiles)
- [DCT Symbols: Alphabets, Order and Validity - All Profiles](#dct-symbols-alphabets-order-and-validity-all-profiles)
- [Weight Grid DCT Symbol Decoding - Full ZStd Profile](#weight-grid-dct-symbol-decoding-full-zstd-profile)
- [Adaptive Quantization - compute_level_scale](#adaptive-quantization-compute_level_scale)
- [Adaptive Quantization - get_max_span_len](#adaptive-quantization-get_max_span_len)
- [Baseline JPEG Quantization Table Sampling](#baseline-jpeg-quantization-table-sampling-for-weight-grid-dct)
- [Weight Grid Decoding - decode_block_weights](#weight-grid-decoding-decode_block_weights)
- [2D IDCT](#2d-idct)
- [Conformance: Accuracy of the DCT Path](#conformance-accuracy-of-the-dct-path)
- [Note on Adaptive Quantization: The Relationship Between Weight Grid Precision and Texture Masking](#note-on-adaptive-quantization-the-relationship-between-weight-grid-precision-and-texture-masking)
- [Reference Implementation Notes (Informative)](#reference-implementation-notes-informative)
  - [The Reference Transcoder's IDCT](#the-reference-transcoders-idct)

_Also see this external post: [Intra-Residual Weight Grid DCT/DST for BC7/ASTC](https://richg42.blogspot.com/2026/06/intra-residual-weight-grid-dctdst-for.html)_

# Intro
This document provides implementation-level specification of the Weight Grid DCT system described conceptually in [XUASTC LDR from a JPEG Perspective](https://github.com/BinomialLLC/basis_universal/wiki/JPEG-for-ASTC).

In addition to simple DPCM coding, XUASTC LDR provides an optional transform-based compression mode for ASTC weight grids. This mode applies a lightweight, JPEG-inspired 2D DCT to each ASTC weight grid (for each interpolation plane), enabling significantly higher compression. 

**The transform decoders apply is the separable 2D orthonormal DCT-III**, which is the exact inverse of the orthonormal DCT-II that an encoder uses as its forward transform (for an 8x8 grid this is the same IDCT as JPEG's). It is applied in the normalized [0,64] ASTC weight grid domain, independent of the block's weight grid BISE level. The exact definition is in [2D IDCT](#2d-idct).

**Like a JPEG decoder, a decoder does not have to compute the IDCT (or the other floating point math of the DCT path) bit-exactly.** Any implementation that meets the accuracy expectation in [Conformance: Accuracy of the DCT Path](#conformance-accuracy-of-the-dct-path) is allowed. Everything else in XUASTC LDR is integer and bit-exact.

**Weight grid DCT can be applied to any XUASTC LDR mode configuration:** single or dual plane, 1-3 subsets, any endpoint or weight BISE range, any partition pattern, and any supported CEM. A strong encoder can evaluate weight grid DCT error while evaluating trial encodings and partition patterns, and choose the configuration that results in the lowest overall perceptual error.

Each ASTC block explicitly signals whether it uses DPCM or DCT for its weight data. When DCT is selected, the grid is encoded as a small number of symbols rather than a full set of weights: a single DC value, followed by a run-length–encoded sequence of AC coefficients ordered via a weight grid size specific zigzag pattern. In the full Zstd profile, these symbols are stored in independent Zstd streams and decoded per block as needed.

The JPEG luminance 8x8 quantization table below can be found in [JPEG Standard - CCITT Rec. T.81 (9/1992 E), Table K.1](https://www.w3.org/Graphics/JPEG/itu-t81.pdf), page 143.

*Important note: A future variant of XUASTC is likely to support additional weight quantization matrices. For example, simpler matrices for normal maps, JPEG-like but rotationally invariant, or matrices designed for block residual coding.*

--- 

# Weight Decoding

To reconstruct the weights, the decoder performs three main steps:

**1. Coefficient decoding**

The process is quite similar to baseline JPEG: The weight DCT DC value is decoded first, and handled specially.

Weight AC symbols are read in a precomputed zigzag order specific to the grid size. Runs of zero coefficients (extremely common) are handled using RLE coding, with an end-of-block (EOB) symbol. AC coefficient magnitudes are 1-255 in the full arithmetic profile (an adaptive model with 255 symbols, coding magnitude - 1) and 1-256 in the hybrid and full Zstd profiles (one byte, coding magnitude - 1); the sign bits are stored uncompressed. Larger AC coefficients (which are extremely rare) can either be clamped during encoding, or the compressor can fall back to DPCM. The exact alphabets, the symbol order and the validity rules are in [DCT Symbols: Alphabets, Order and Validity](#dct-symbols-alphabets-order-and-validity-all-profiles).

**2. Dequantization with Adaptive Quantization (AQ)**

Unlike JPEG, which uses a fixed quantization matrix, XUASTC LDR weight-grid DCT uses a hybrid of a classic JPEG 8×8 luma quantization table and an adaptive scale factor computed per block. The adaptive scale incorporates two block-dependent factors:

    * Weight plane endpoint span length, representing how much color variation that block's weight plane can express, and
    * Weight precision, derived from the block’s ASTC weight ISE range.

These factors modulate the effective AC coefficient quantization to compensate for the decoded block's pixel dynamic range defined by the block's endpoints. The 8x8 quantization table is resampled via bilinear interpolation: the quant step of the grid's DCT coefficient (x, y) is sampled at table position (x × 8/block_width, y × 8/block_height), clamped to 7, where block_width and block_height are the ASTC block's dimensions in texels. The weight grid's dimensions are not used: because of weight grid bilinear upsampling, coefficient x of any grid width spans the same number of half cycles across the block, so its spatial frequency in texels depends only on the block size. Each weight plane in dual plane blocks is decompressed separately. 

**3. Orthonormal inverse DCT (DCT-III)**

After deadzone dequantization, the AC and DC coefficients form a complete DCT block of the same dimensions as the ASTC weight grid. The decoder applies a 2D orthonormal inverse DCT (DCT-III) to recover a continuous-valued weight grid. The specification allows this IDCT step to be implemented using either floating-point or integer arithmetic, and does not require it to be bit-exact: see [Conformance: Accuracy of the DCT Path](#conformance-accuracy-of-the-dct-path) for the accuracy a decoder is expected to meet, and [The Reference Transcoder's IDCT](#the-reference-transcoders-idct) for the reference implementation's outer-product summation order.

**4. Weight Re-Quantization**

The reconstructed normalized [0,64] weight grid values are then rounded (`int(w + 0.5)`), clamped to [0,64] and quantized into the block’s ASTC weight ISE domain. Each weight is mapped through a corresponding ASTC weight value quantization table (`m_val_to_ise`, 65 entries) to yield the exact ISE code used in the final ASTC block. The table gives the ISE symbol whose unquantized weight is nearest; ties go to the lowest ISE symbol, which is not always the lower weight value in trit/quint ranges (6 levels, `BISE_6_LEVELS`: the unquantized weights of ISE 0..5 are 0, 64, 12, 52, 25, 39, so value 58 maps to ISE 1 (64), not ISE 3 (52)). The table is defined in [Endpoint Conversion: ISE ranges and the quantization tables](XUASTC-LDR-Endpoint-Conversion-for-DPCM-Prediction#ise-ranges-and-the-endpoint-quantization-tables). This ensures full compatibility with the ASTC format: once the weight grid has been reconstructed, no further adjustments are needed before constructing the final ASTC block bit pattern.

The DCT mode is entirely local to each block - reconstructed weights do not influence prediction of neighboring blocks and do not feed into any other XUASTC decoding stage: no predictor, context or model reads a neighboring block's weights (solid color prediction, endpoint prediction and the adaptive quantization span use endpoints only, and the DCT/DPCM decision context uses only the neighbors' DCT flags). The only way reconstructed weights reach another block is a RUN, which copies the previous block, weights included, unchanged: any IDCT difference in that block is repeated in the run's blocks, but never amplified. This property makes the DCT transform safe to implement in floating point, while enabling aggressive compression on blocks where DPCM would be suboptimal.

--- 

# Zigzag Order Generation (All Profiles)

The following pseudo-code describes how XUASTC LDR constructs a DCT coefficient zigzag sequence ordering for an arbitrary `width × height` ASTC weight grid size. This zigzag pattern is used when encoding and decoding DCT AC coefficients. The reference transcoder precomputes this zigzag order sequence for all valid ASTC weight grid dimensions at initialization. This zigzag pattern is used to map between 1D coefficient indices and 2D DCT positions.

```pseudo
function generate_zigzag_order(width: int, height: int) -> int[] or null
{
    assert((width  > 0) and (height > 0));

    const total: int = width * height;

    # Allocate output array of size `total`
    pOrder: int[] = allocate_int_array(total);

    idx: int = 0;

    # Walk over all anti-diagonals with sum index s = x + y
    for (s: int = 0; s < (width + height - 1); ++s)
    {
        # Start x at max(0, s - height + 1), end at min(s, width - 1)
        x_start: int = (s < height) ? 0 : (s - height + 1);
        x_end:   int = (s < width)  ? s : (width - 1);

        # Diagonal size
        diag_size: int = x_end - x_start + 1;

        # Temporary array for this diagonal
        pDiag: int[] = allocate_int_array(diag_size);

        j: int = 0;
        for (x: int = x_start; x <= x_end; ++x)
        {
            y: int = s - x;
            assert(j < diag_size);
            pDiag[j] = x + y * width;
            ++j;
        }

        # Reverse direction on odd diagonals to achieve zigzag ordering
        if ((s & 1) == 1)
        {
            for (k: int = diag_size - 1; k >= 0; --k)
            {
                assert(idx < total);
                pOrder[idx] = pDiag[k];
                ++idx;
            }
        }
        else
        {
            for (k: int = 0; k < diag_size; ++k)
            {
                assert(idx < total);
                pOrder[idx] = pDiag[k];
                ++idx;
            }
        }

        free(pDiag);
    }

    return pOrder;
}
```

Zigzag index 0 is always the DC position (0,0). A grid position `idx` is the raster index `x + y * width`, so `x = idx % width` is the horizontal frequency and `y = idx / width` the vertical frequency. Example, a 4x2 grid: 0, 1, 4, 5, 2, 3, 6, 7.

---

# DCT Symbols: Alphabets, Order and Validity (All Profiles)

This section is normative for all three profiles. The entropy coding of each symbol (which Zstd stream, which arithmetic model and its contexts) is defined on the profile pages ([Full Zstd profile](XUASTC-LDR-Specification), [Arithmetic and hybrid profiles](XUASTC-LDR-Arithmetic-Profile)); this section defines what the symbols mean and which values are valid.

**Which grids.** A DCT-coded plane is a weight grid of `grid_width x grid_height` weights, each dimension in [2, 12] and no larger than the block's dimension, with at most 64 weights in total over all planes (`grid_width * grid_height * num_planes <= 64`). Every XUASTC LDR configuration satisfies this. Let `total = grid_width * grid_height` (the weights of one plane).

**Planes.** A block that uses DCT codes each weight plane separately: plane 0, then (for a dual plane block) plane 1. Each plane has its own DC symbol, its own AC symbol list and its own [adaptive quantization span](#adaptive-quantization-get_max_span_len). In XUASTC LDR a dual plane block always has a single subset.

**Per plane, in this order:**

**Step 1, the DC (mean) symbol** `dc_sym`. The number of DC levels depends only on the block's weight ISE range:

| Weight ISE range | Weight levels | `num_dc_levels` | DC scale | Mean weight | Full Zstd / hybrid | Full arithmetic |
|---|---|---|---|---|---|---|
| `BISE_2_LEVELS`..`BISE_8_LEVELS` (0..5) | 2, 3, 4, 5, 6, 8 | 9 (`DCT_MEAN_LEVELS0`) | 1/8 | `dc_sym * 8` | 4 bits from the `mean0` stream | 9-symbol model |
| `BISE_10_LEVELS`..`BISE_32_LEVELS` (6..11) | 10, 12, 16, 20, 24, 32 | 33 (`DCT_MEAN_LEVELS1`) | 1/2 | `dc_sym * 2` | 1 byte from the `mean1` stream | 33-symbol model |

Encoders MUST write `dc_sym < num_dc_levels` (0..8 or 0..32), so the mean weight is in [0,64]. In the full arithmetic profile this is enforced structurally by the 9- and 33-symbol models. In the Zstd and hybrid profiles, values `>= num_dc_levels` (9..15 in `mean0`, 33..255 in `mean1`) are non-conforming encoder output: conforming decoders **may either reject** them as invalid or tolerate them by computing `mean_weight = dc_sym / scaled_dc_scale` and clamping the final reconstructed weights to `[0, 64]` (which is what the C++, Rust, and C# reference decoders do — see [Reference Implementation Notes](#reference-implementation-notes-informative)); valid bitstreams never contain them.

**Step 2, the AC symbols**, starting at zigzag position `pos = 1`, repeated while `pos < total`:
- a **run** symbol `run`. Full Zstd / hybrid: 1 byte from the `run` stream. Full arithmetic: a 65-symbol model. `run = 64` is **EOB**: the plane's remaining AC coefficients are all zero, and this plane's AC symbols end. Any other `run` is the number of zero coefficients skipped in zigzag order: `pos += run`, and then `pos` MUST be less than `total` (a run that reaches or passes the end of the grid makes the stream invalid; the decoder rejects it). So only `run` values 0..63 (and, more precisely, up to `total - 1 - pos`) and 64 are valid, and Zstd/hybrid byte values 65..255 are always invalid.
- a **sign** bit: Full Zstd / hybrid: 1 bit from the `sign` stream. Full arithmetic: one raw (equiprobable) bit. 1 means negative.
- a **magnitude** symbol `m`, coding `magnitude - 1`. Full Zstd / hybrid: 1 byte from the `coeff` stream, so the magnitude is 1..256. Full arithmetic: a 255-symbol model, so the magnitude is 1..255.
- the coefficient `(sign ? -(m + 1) : (m + 1))` is placed at zigzag position `pos`, then `pos += 1`.

In the arithmetic profile the three symbols of one coefficient are decoded in the order run, sign, magnitude. In the Zstd and hybrid profiles each symbol kind has its own stream, so only the order within each stream matters.

**EOB is only coded when needed.** When the last coefficient lands on the last zigzag position (`pos` becomes `total`), the plane's AC list ends without an EOB symbol: the decoder does not read one. A plane with no AC coefficients codes an EOB as its first run symbol (a DC-only plane is valid). A plane therefore has at most `total - 1` AC coefficients, and each coefficient is nonzero.

**Magnitude limits.** `DCT_MAX_ARITH_COEFF_MAG = 255` is the largest magnitude the arithmetic profile can code (structural, due to the 255-symbol model); the Zstd and hybrid profiles can code magnitude 256, which is valid and decoders must accept.

**DCT quality `q`.** `q = int_q / 2`, from the 8-bit DCT quality field of the level header, which is present only when the header's DCT flag is set. With DCT enabled `int_q` MUST be in [1, 200] (q in {0.5, 1.0, ..., 100.0}); 0 and 201..255 are invalid. The header layouts are on the profile pages.

---

# Weight-Grid DCT Symbol Decoding (Full ZStd Profile)

The following pseudo-code describes how the decoder retrieves the per-block
DCT symbols (DC value + run-length encoded AC coefficients) once it determines
that weight-grid DCT is active for the current block.

This logic occurs inside the main block-decoding loop of the Full Zstd profile,
after reading `mode_byte` and verifying the global `use_dct` flag. The hybrid profile reads the DCT symbols
from the same kinds of byte streams in the same way (only its DCT on/off decision is arithmetic coded); the
full arithmetic profile decodes the same symbols with adaptive models (see
[DCT Symbols: Alphabets, Order and Validity](#dct-symbols-alphabets-order-and-validity-all-profiles)).

```pseudo
const SCALED_WEIGHT_BASE_CODING_SCALE = .5f;

uint32_t get_num_weight_dc_levels(uint32_t weight_ise_range)
{
    float scaled_weight_coding_scale = SCALED_WEIGHT_BASE_CODING_SCALE;
    if (weight_ise_range <= astc_helpers::BISE_8_LEVELS)
        scaled_weight_coding_scale = 1.0f / 8.0f;

    return (uint32_t)(64.0f * scaled_weight_coding_scale) + 1;
}

const DCT_RUN_LEN_EOB_SYM_INDEX = 64;
const DCT_MEAN_LEVELS0 = 9, DCT_MEAN_LEVELS1 = 33;

# Determine if the current block actually uses DCT
block_used_dct = false

# global use_dct flag, decoded from the Zstd profile System Header
if use_dct: 
    block_used_dct = ((mode_byte & XUASTC_LDR_MODE_BYTE_USE_DCT) != 0)

if block_used_dct:

    # Determine how many DC-level symbols exist for this block's weight ISE range
    num_dc_levels = get_num_weight_dc_levels(log_blk.weight_ise_range)
    syms.num_dc_levels = num_dc_levels

    # Each ASTC block may have 1 or 2 interpolation planes
    for plane_iter in range(total_planes):

        # Reset AC coefficient list
        syms.coeffs.clear()

        # Decode the DC coefficient symbol.
        # Weight ranges up to BISE_8_LEVELS use a 4-bit DC symbol (valid: 0..8), the others a 1-byte DC symbol (valid: 0..32).
        # Values >= num_dc_levels are non-conforming encoder output; decoders may reject or clamp after IDCT (see above).
        if num_dc_levels == DCT_MEAN_LEVELS1:
            syms.dc_sym = mean1_bytes.get_bits8()
        else:
            syms.dc_sym = mean0_bits.get_bits4()

        # AC decoding uses zigzag order, starting at index 1 (0 is DC)
        cur_zig_ofs = 1

        # Repeatedly read run-lengths and AC coefficient magnitudes.
        # total_weights = grid_width * grid_height (one plane). When the last coefficient lands on
        # the last zigzag position, the loop ends without reading an EOB.
        while cur_zig_ofs < total_weights:

            run_len = run_bytes.get_bits8()

            # If run_len equals the EOB marker, AC decoding stops
            if run_len == DCT_RUN_LEN_EOB_SYM_INDEX:
                break

            # Advance by the run length (skip zeros)
            cur_zig_ofs += run_len

            # If we run past the coefficient count, this is an error
            if cur_zig_ofs >= total_weights:
                ERROR("DCT decode error: illegal zigzag offset")
                return false

            # Read sign and magnitude of the next nonzero AC coefficient
            sign_bit  = sign_bits.get_bits1()
            magnitude = coeff_bytes.get_bits8() + 1

            if sign_bit != 0:
                magnitude = -magnitude

            # Store the (run_len, coefficient) pair
            syms.coeffs.push_back( coeff(run_len, magnitude) )

            # Advance to the next zigzag position
            cur_zig_ofs += 1

        # At this point syms contains:
        #   - syms.dc_sym          (DC coefficient symbol)
        #   - syms.coeffs[]        (RLE-coded AC coefficient list)

        # Reconstruct the weight grid via inverse quantization and IDCT
        if not grid_dct.decode_block_weights(
                dct_q,      # global DCT q factor (header field / 2, in {0.5, 1.0, ..., 100.0}), read from the Zstd profile System Header
                plane_iter, # weight plane index (0 or 1)
                log_blk,    # the destination ASTC logical block 
                dct_work,   # IDCT temporary work buffer
                syms ):     # decoded symbols
            ERROR("DCT decode failed")
            return false

# If block_used_dct == false, fallback to weight-grid DPCM decoding (handled elsewhere)
```

---

# Adaptive Quantization: `compute_level_scale()`

The following pseudo-code computes the adaptive per-block quantization scale (“level_scale”) used
for DCT coefficient dequantization in the weight-grid DCT path. Like the IDCT, this floating point math isn't required to be bit-exact (see [Conformance: Accuracy of the DCT Path](#conformance-accuracy-of-the-dct-path)). But the quant steps derived from level_scale are rounded to integers, so a different precision or operation order can very rarely change a quant step by 1, and that changes the dequantized coefficient by its whole magnitude (plus 0.5 in the deadzone case), which can move that block's DCT-derived weights by more than one step. Decoders should therefore compute level_scale and the quant steps the way the reference code does: IEEE-754 single precision (float32) operations in the order shown here and in [sample_quant_table()](#baseline-jpeg-quantization-table-sampling-for-weight-grid-dct), with no fused multiply-add.

```pseudo
# Precomputed table used for adjusting quantization strength based on
# the ASTC weight ISE range (i.e., number of weight levels).
# These factors compensate for the quantization noise introduced at low weight BISE levels, 
# which becomes spread across multiple AC coefficients in the frequency domain.
#
# g_scale_quant_steps[BISE_2_LEVELS .. BISE_32_LEVELS]
# Standard FNV-1a 64-bit self-check (12 little-endian IEEE-754 float32 values = 48 bytes): 0x90AE677C3E4599FC
float g_scale_quant_steps[12] = { 
    1.51333141f, 1.41198814f, 1.35588217f, 1.31743157f, 
    1.28835952f, 1.24573100f, 1.21481407f, 1.19067919f, 
    1.15431654f, 1.12734985f, 1.10601568f, 1.07348967f 
};

# Precision note: all floating-point operations in compute_level_scale(), get_max_span_len(), and
# sample_quant_table() are evaluated in IEEE-754 single precision (float32) with per-operation
# rounding and no FMA contraction so all implementations match the reference quant steps bit-for-bit.
function compute_level_scale(
        q: float,                 # global DCT quality: header field / 2, in {0.5, 1.0, ..., 100.0}
        span_len: float,          # endpoint span length of the weight plane
        weight_ise_range: int     # ASTC weight ISE range (BISE_2_LEVELS..BISE_32_LEVELS)
    ) -> float
{
    # Ensure weight_ise_range is within the legal ASTC domain.
    assert(weight_ise_range >= BISE_2_LEVELS and weight_ise_range <= BISE_32_LEVELS)

    #--------------------------------------------------------------------------------------
    # 1. Standard JPEG-style global quality factor scaling
    #--------------------------------------------------------------------------------------
    # Clamp q into [1,100] (only here: q = 0.5 is used as 1. sample_quant_table() tests the unclamped q)
    q = clamp(q, 1.0f, 100.0f)

    float level_scale

    if q < 50.0f:
        # JPEG convention for q<50
        level_scale = 5000.0f / q
    else:
        # JPEG convention for q>=50
        level_scale = 200.0f - 2.0f * q

    # Convert JPEG’s quant scaling (0..100) to a normalized scale
    level_scale = level_scale * 0.01f   # multiply by float32 constant 0.01f (0x3C23D70A); do not divide by 100.0f

    #--------------------------------------------------------------------------------------
    # 2. Adaptive quantization based on largest block endpoint span of any subset
    #--------------------------------------------------------------------------------------
    # Span floor prevents overly aggressive scaling for tiny spans.
    const float span_floor = 14.0f

    # span_len is the endpoint range the weights lerp between.
    # Smaller spans → higher adaptive_factor → more aggressive quant.
    # This is a normalization factor, as the input signal into the DCT is always [0,64].
    float adaptive_factor = 64.0f / max(span_len, span_floor)

    #--------------------------------------------------------------------------------------
    # 3. Adaptive scaling based on number of ASTC weight levels
    #--------------------------------------------------------------------------------------
    # The fewer ISE levels available, the more weight quant noise will spread
    # into multiple AC coefficients. g_scale_quant_steps compensates.
    float weight_quant_adaptive_factor = g_scale_quant_steps[weight_ise_range]

    adaptive_factor = adaptive_factor * weight_quant_adaptive_factor

    #--------------------------------------------------------------------------------------
    # 4. Combine JPEG global scaling with adaptive scaling
    #--------------------------------------------------------------------------------------
    level_scale = level_scale * adaptive_factor

    # Larger level_scale → heavier quantization of AC coefficients.
    return level_scale
}
```

# Adaptive Quantization: `get_max_span_len()` 

---

This function computes the *endpoint span length* used by Adaptive Quantization (AQ)
during weight-grid DCT decoding.  
The span measures the magnitude of color variation represented by a block’s
interpolation plane(s). Dual-plane and single-plane blocks use different rules.

The span uses the current block's final endpoints (after endpoint DPCM, reuse or raw decoding), decoded to 8-bit RGBA
with `decode_endpoints()`, the ASTC LDR endpoint decode described in
[Endpoint Conversion: decode_endpoints()](XUASTC-LDR-Endpoint-Conversion-for-DPCM-Prediction#decode_endpoints) (alpha is 255
for CEMs without alpha). All subsets of an XUASTC LDR block use the same CEM, which is why only `color_endpoint_modes[0]`
is read, and a dual plane block always has one subset. The reference code computes the squares, sums and square roots in
float32 (`sqrtf`); like the rest of this float math it only affects the result through the quant steps.

```pseudo
function get_max_span_len(log_blk: astc_logical_block, plane_index: uint32_t) -> float
{
    span_len: float = 0.0

    #----------------------------------------------------------------------
    # Case 1: Dual-plane block
    #   A dual-plane block encodes two independent interpolation planes.
    #
    #   plane_index == 0 → use all color channels EXCEPT the CCS selector
    #   plane_index == 1 → use ONLY the CCS selector channel
    #
    # Spatial span = sqrt( Σ (ΔC)^2 ) over the selected channels.
    #----------------------------------------------------------------------

    if log_blk.dual_plane == true:
    {
        # Decode low/high endpoints for the first subset (subset 0) by following the ASTC 
        # specification for endpoint dequantization and decoding to RGBA
        color32 l, h
        decode_endpoints(
            log_blk.color_endpoint_modes[0],
            log_blk.endpoints,
            log_blk.endpoint_ise_range,
            l, h)

        # Accumulate squared differences depending on plane_index:
        # plane_index == 0 uses all channels EXCEPT CCS; plane_index == 1 uses ONLY CCS.
        for c in 0 .. 3:     # c = R,G,B,A channels
            if plane_index == 0:
                # Include all components EXCEPT the selected one
                if c != log_blk.color_component_selector:
                    span_len += square( float(h[c]) - float(l[c]) )
            else:
                # Only include the selected component (plane_index == 1)
                if c == log_blk.color_component_selector:
                    span_len += square( float(h[c]) - float(l[c]) )

        # Final span length is Euclidean magnitude
        span_len = sqrtf(span_len)
    }

    #----------------------------------------------------------------------
    # Case 2: Single-plane block
    #   Compute the span for each partition separately. The block's
    #   effective span is the maximum span over all partitions.
    #----------------------------------------------------------------------
    else:
    {
        for i in 0 .. (log_blk.num_partitions - 1):

            # Decode endpoints for partition i
            color32 l, h
            offset = i * get_num_cem_values(log_blk.color_endpoint_modes[0])
            decode_endpoints(
                log_blk.color_endpoint_modes[0],
                log_blk.endpoints + offset,
                log_blk.endpoint_ise_range,
                l, h)

            # Compute 4-channel Euclidean span for this partition
            part_span_len = sqrtf(
                  square( float(h.r) - float(l.r) )
                + square( float(h.g) - float(l.g) )
                + square( float(h.b) - float(l.b) )
                + square( float(h.a) - float(l.a) )
            )

            # Take maximum over partitions
            span_len = max(span_len, part_span_len)
    }

    return span_len
}
```

---

# Baseline JPEG Quantization Table Sampling for Weight-Grid DCT

The following pseudo-code describes how XUASTC LDR samples a quantization
value from the modified JPEG baseline luma quantization matrix, scaled by
block-dependent Adaptive Quantization (AQ).  This value is used to dequantize 
each AC DCT coefficient in the ASTC weight-grid
DCT path (but not DC coefficients which are handled specially).

```pseudo
struct sample_quant_table_state
{
    float m_q             # JPEG-style quality factor (header field / 2: 0.5..100, unclamped)
    float m_sx            # horizontal scale for mapping grid freq → JPEG freq
    float m_sy            # vertical scale
    float m_level_scale   # adaptive per-block quantization scale (AQ)

    function init(q: float,
                  block_width: uint32_t,
                  block_height: uint32_t,
                  level_scale: float)
    {
        m_q = q
        m_level_scale = level_scale

        Bx = block_width
        By = block_height

        # JPEG matrix is 8×8, so scale by 8/Bx and 8/By (in float32)
        m_sx = 8.0f / float(Bx)
        m_sy = 8.0f / float(By)
    }
}

# The first entry (0,0 - DC) has been modified from the original JPEG table value (16) to slightly
# lower the DC value when sampling via bilinear interpolation, improving low-frequency
# retention for ASTC grids. Note the DC coefficient is handled specially, and is not 
# dequantized using this matrix.
# Standard FNV-1a 64-bit self-check (64 row-major uint8_t entries = 64 bytes): 0xAEB6596209AF0419
int g_baseline_jpeg_y[8][8] = 
{
    {  4, 11, 10, 16, 24, 40, 51, 61 },	
    { 12, 12, 14, 19, 26, 58, 60, 55 },
    { 14, 13, 16, 24, 40, 57, 69, 56 },
    { 14, 17, 22, 29, 51, 87, 80, 62 },
    { 18, 22, 37, 56, 68,109,103, 77 },
    { 24, 35, 55, 64, 81,104,113, 92 },
    { 49, 64, 78, 87,103,121,120,101 },
    { 72, 92, 95, 98,112,100,103, 99 }
};

# This function bilinearly samples the JPEG luma quant table at a 2D grid-scaled
# location (rx, ry) and multiplies by the block's AQ level_scale.
# The result determines the quant step for a specific DCT coefficient (x,y). 
function sample_quant_table(state: sample_quant_table_state,
                            x: uint32_t,
                            y: uint32_t) -> int
{
    # Reference rule: (x,y) must not both be zero (DC is handled separately)
    assert(x != 0 or y != 0)

    # If quality (the unclamped header q = q_field / 2.0f, NOT the clamped q inside compute_level_scale)
    # >= 100.0f → maximal quality → quant scale = 1 (only q = 100.0f, header field 200)
    if state.m_q >= 100.0f:
        return 1

    # ---------------------------------------------------------------------
    # Compute scaled sampling coordinates in JPEG frequency space
    # ---------------------------------------------------------------------
    ny = float(y)
    ry = ny * state.m_sy

    nx = float(x)
    rx = nx * state.m_sx

    assert(x != 0 or y != 0)

    # Clamp sampling coordinates to JPEG’s 8×8 domain
    i = clamp(rx, 0.0f, 7.0f)
    j = clamp(ry, 0.0f, 7.0f)

    # Integer bounding box for bilinear interpolation
    i0 = int(i)
    j0 = int(j)
    i1 = min(i0 + 1, 7)
    j1 = min(j0 + 1, 7)

    # Fractional parts for bilinear interpolation
    ti = i - float(i0)
    tj = j - float(j0)

    # ---------------------------------------------------------------------
    # Bilinear interpolation of JPEG quant table (IEEE-754 float32, no FMA)
    # ---------------------------------------------------------------------
    a = (1.0f - ti) * float(g_baseline_jpeg_y[j0][i0]) +
         ti         * float(g_baseline_jpeg_y[j0][i1])

    b = (1.0f - ti) * float(g_baseline_jpeg_y[j1][i0]) +
         ti         * float(g_baseline_jpeg_y[j1][i1])

    base = (1.0f - tj) * a + tj * b

    # ---------------------------------------------------------------------
    # Apply adaptive per-block quant scaling, round to int
    # ---------------------------------------------------------------------
    quant_scale = int(base * state.m_level_scale + 0.5f)

    # Clamp to minimum of 1
    quant_scale = max(1, quant_scale)

    return quant_scale
}
```

Recommended precision (see [compute_level_scale()](#adaptive-quantization-compute_level_scale) and [Conformance](#conformance-accuracy-of-the-dct-path)): evaluating `m_sx = 8.0f / Bx`, `m_sy = 8.0f / By`, the bilinear interpolation of `base`, and `int(base * level_scale + 0.5f)` in IEEE-754 single precision (`float32`, per-operation rounding, no FMA) matches the reference quant steps. Because `base` depends only on `(Bx, By, x, y)`, implementations may precompute it per block size.

**Worked IEEE-754 `float32` Example (`q = 80.0f`, `6×6` block, `span_len = 100.0f`, `weight_ise_range = 8` [`BISE_16_LEVELS`], `(x = 1, y = 1)`):**
- `q_scale = (200.0f - 2.0f * 80.0f) * 0.01f = 40.0f * 0.01f = 0.399999976f` (`0x3ECCCCCC`) *(note: multiplying by `0.01f` [`0x3C23D70A`] instead of dividing by `100.0f` [`0x3ECCCCCD`] differs by 1 ULP here)*
- `64.0f / 100.0f = 0.639999986f` (`0x3F23D70A`), `adaptive_factor = 0.639999986f * 1.15431654f = 0.738762558f` (`0x3F3D1F8B`)
- `level_scale = 0.399999976f * 0.738762558f = 0.295505017f` (`0x3E974C6F`)
- `m_sx = m_sy = 8.0f / 6.0f = 1.33333337f` (`0x3FAAAAAB`), bilinear `base(1, 1) = 13.1111107f` (`0x4151C71C`)
- `quant_scale = int(13.1111107f * 0.295505017f + 0.5f) = int(4.37439919f) = 4` (`0x408BFB14`).

# Weight Grid Decoding: `decode_block_weights()`

This function reconstructs a grid of ASTC block weights, for a single plane, from their compressed representation. It begins by determining the block’s grid dimensions, adaptive quantization parameters, and the appropriate DCT transform tables. The function then decodes and dequantizes the DC and AC DCT coefficients, applying deadzone quantization for most AC frequencies and standard linear dequantization for the lowest-frequency (and perceptually most significant) AC terms. 

These coefficients are arranged in zigzag order, expanded through run-length decoding, and assembled into a full 2D DCT coefficient grid. A 2D inverse DCT (orthonormal DCT-III) is then applied to convert the frequency-domain information back into spatial-domain weight values, which always range from [0,64] independent of the block's BISE weight range. 

Finally, the function adds back the DC mean, clamps the results to the valid dequantized [0,64] ASTC weight range, maps them through the BISE quantization table, and writes the completed ASTC BISE encoded weights into the block’s output structure. This procedure fully reverses the weight-grid compression process, restoring the quantized and BISE encoded texel interpolation weights needed for ASTC texture decoding.

```pseudo
const DEADZONE_ALPHA = .5f;

# q: global DCT q factor in {0.5, 1.0, ..., 100.0} (header field / 2) - read from system header
# plane_index: [0,1]
# log_blk: Current block's ASTC logical block struct (where decoded weights are placed)
# dct_work: Temporary buffers for IDCT
# syms: Decoded DC/AC symbols from compressed stream
function decode_block_weights(q, plane_index, log_blk, dct_work, syms):

    # ------------------------------------------------------------
    # 1. Retrieve weight grid dimensions and transform parameters
    # ------------------------------------------------------------
    grid_w  = log_blk.grid_width
    grid_h  = log_blk.grid_height
    total   = grid_w * grid_h
    num_planes = (log_blk.dual_plane) ? 2 : 1

    zigzag = precomputed zigzag order for (grid_w × grid_h)
    DCT    = orthonormal 2D DCT-III (the inverse of the orthonormal DCT-II) initialized with DCT.init(rows = grid_h, cols = grid_w), see "2D IDCT"
    # Note: for bitwise-exact (--strict) decoding matching the reference C++/Rust/C# transcoders,
    # follow the exact float32 basis constants and sparse outer-product summation order in
    # "The Reference Transcoder's IDCT" at the bottom of this document.

    # ------------------------------------------------------------
    # 2. Compute adaptive quantization scaling
    # ------------------------------------------------------------
    span_len = get_max_span_len(log_blk, plane_index)
    level_scale = compute_level_scale(q, span_len, log_blk.weight_ise_range)

    scaled_dc_scale =
        if (log_blk.weight_ise_range <= astc_helpers::BISE_8_LEVELS) then (1/8)
        else SCALED_WEIGHT_BASE_CODING_SCALE

    mean_weight = syms.dc_sym / scaled_dc_scale   # exactly dc_sym * 8 or dc_sym * 2, in [0,64] for a valid dc_sym

    # ------------------------------------------------------------
    # 3. Dequantize all AC coefficients using zigzag traversal
    # ------------------------------------------------------------
    # Reference precision note: for bitwise-exact (--strict) decoding, evaluate all arithmetic in
    # steps 3 and 5 (`tau`, `mag`, `value * quant_step`, `mean_weight + idct_coeffs[...]`, and `+ 0.5f`)
    # in IEEE-754 single precision (float32) with per-operation rounding and no FMA contraction.
    dct_coeffs = array(total) filled with 0
    zig = 1        # DC is index 0

    for each (run_len, value) in syms.coeffs:
        # Normative rule: every AC run must land strictly inside [1, total - 1].
        # Reaching or passing `total` is always a decode error (never silent truncation).
        zig += run_len
        if zig >= total:
            return false # decode error

        idx = zigzag[zig]
        x = idx % grid_w
        y = idx / grid_w

        quant_step = sample_quant_table(quant_state, x, y)   # quant_state.init(q, block_width, block_height, level_scale), once per plane

        # normal or deadzone dequantization of AC coefficient
        if (x,y) == (1,0) or (x,y) == (0,1):
            dct_coeffs[idx] = value * quant_step
        else if value == 0 or quant_step <= 0:
            dct_coeffs[idx] = 0
        else:
            tau = DEADZONE_ALPHA * quant_step
            mag = tau + abs(value) * quant_step
            dct_coeffs[idx] = (value < 0) ? -mag : mag

        zig += 1

    # ------------------------------------------------------------
    # 4. Apply 2D IDCT (orthonormal DCT-III)
    # ------------------------------------------------------------
    idct_coeffs = DCT.inverse(dct_coeffs, dct_work)

    # ------------------------------------------------------------
    # 5. Reconstruct final grid weights using BISE mapping
    # ------------------------------------------------------------
    # quant_tab[] converts [0,64] values to the nearest quantized ASTC BISE index
    quant_tab = g_dequant_tables.get_weight_tab(log_blk.weight_ise_range).m_val_to_ise   # 65 entries: [0,64] value -> ISE symbol of the nearest dequantized weight (ties: lowest ISE index)

    for y in 0 .. grid_h-1:
        for x in 0 .. grid_w-1:

            # Add mean_weight (this could also be done via placing it into the DC coefficient before IDCT), round to int with int(w + 0.5) and clamp to [0,64]. (Folding the mean into the DC coefficient instead is equivalent up to float rounding.)
            w = mean_weight + idct_coeffs[y * grid_w + x]
            w = int(w + 0.5)    # add 0.5, then truncate toward zero: x.5 always rounds up (2.5 gives 3). Negative values give 0 after the clamp either way
            w = clamp(w, 0, 64)

            # Write plane weight 
            out_index = (x + y * grid_w) * num_planes + plane_index
            log_blk.weights[out_index] = quant_tab[w]

    return true
```

---

# 2D IDCT

> **Bit-exact (`--strict`) shortcut:** If you are aiming for bitwise-exact agreement with the reference C++, Rust, and C# decoders (Tier 2), skip the generic separable `dct2f` definition below and implement **[The Reference Transcoder's IDCT](#the-reference-transcoders-idct)** directly — it uses precomputed `float32` basis constants `C_N[k][x]` (FNV-1a `0x9584B56E5C46B7D1`) and sparse outer-product summation strictly in decode/zigzag order (not raster order).

This function implements an orthonormal 2D inverse DCT (DCT-III) used to reconstruct ASTC decoder weight grids from their frequency-domain representation. It operates as a separable transform: a vertical 1D IDCT is applied first, followed by a horizontal 1D IDCT, using cosine and α-scaling tables generated during initialization. 

Because 2D ASTC weight grids may have several different dimensions (2-12 on each dimension, potentially non-square), the basis tables for every supported grid size should be prepared once before any blocks are decoded, avoiding repeated trigonometric evaluation during runtime. The pseudo-code below defines the transform: the orthonormal 2D IDCT, `out[r][c] = sum over u, v of alpha(u) cos(pi (2r+1) u / (2 gh)) * alpha(v) cos(pi (2c+1) v / (2 gw)) * in[u][v]`, with `alpha(0) = sqrt(1/N)` and `alpha(k>0) = sqrt(2/N)` for a transform of size N. **The IDCT, and the other floating point math of the DCT path (the [adaptive quantization scale](#adaptive-quantization-compute_level_scale), the [quant table sampling](#baseline-jpeg-quantization-table-sampling-for-weight-grid-dct) and the dequantization), is not required to be bit-exact.** As with JPEG decoders, how to implement it is up to the implementer: float (any precision, any summation order, with or without fused multiply-add) or integer, straightforward or factorized (Loeffler, AAN, Chen, or other well-known DCT decompositions), as long as the decoder meets the accuracy expectation in [Conformance: Accuracy of the DCT Path](#conformance-accuracy-of-the-dct-path). Implementations may therefore differ slightly in the DCT-derived weights: with the reference quant steps, a final [0,64] weight value can occasionally differ by 1 near a rounding boundary. Everything else in the format is integer and exact (the bitstream, endpoints, modes, partitions, DPCM weights, and the final rounding rule `int(w + 0.5)` clamped to [0,64] applied to whatever value the IDCT produced). The DCT path is local to each block, so these differences never propagate (see above). The pseudo-code evaluates the cosines at initialization and multiplies by alpha separately; the reference transcoder's own choices are described, informatively, in [The Reference Transcoder's IDCT](#the-reference-transcoders-idct) below.

```pseudo
class dct2f:
    constant MAX_SIZE = 12 # max grid dimension for ASTC is 12

    members:
        rows        # number of DCT rows (height = grid_h)
        cols        # number of DCT columns (width = grid_w)
        c_col[]     # cosine table for vertical dimension:   c_col[u * rows + row]
        c_row[]     # cosine table for horizontal dimension: c_row[v * cols + col]
        a_col[]     # alpha(u) scaling for rows
        a_row[]     # alpha(v) scaling for cols

    constructor:
        rows = 0
        cols = 0

    -------------------------------------------------------------------------
    function init(rows, cols)
    -------------------------------------------------------------------------
    if rows < 2 or rows > MAX_SIZE or cols < 2 or cols > MAX_SIZE:
        assert false
        return false

    self.rows = rows
    self.cols = cols

    allocate c_col   of size rows * rows, zero-filled
    allocate c_row   of size cols * cols, zero-filled
    allocate a_col   of size rows, zero-filled
    allocate a_row   of size cols, zero-filled

    pi = 3.14159265358979323846

    # alpha scaling for orthonormal DCT
    inv_m = 1.0 / rows
    a_col[0] = sqrt(inv_m)
    for u in 1 .. rows-1:
        a_col[u] = sqrt(2.0 * inv_m)

    inv_n = 1.0 / cols
    a_row[0] = sqrt(inv_n)
    for v in 1 .. cols-1:
        a_row[v] = sqrt(2.0 * inv_n)

    # precompute cosine terms for vertical dimension
    for u in 0 .. rows-1:
        for row in 0 .. rows-1:
            angle = pi * (2*row + 1) * u / (2 * rows)
            c_col[u * rows + row] = cos(angle)

    # precompute cosine terms for horizontal dimension
    for v in 0 .. cols-1:
        for col in 0 .. cols-1:
            angle = pi * (2*col + 1) * v / (2 * cols)
            c_row[v * cols + col] = cos(angle)

    return true

    -------------------------------------------------------------------------
    # convenience wrapper: stride is cols
    -------------------------------------------------------------------------
    function inverse(src, dst, work)
    call inverse(src, cols, dst, cols, work)

    -------------------------------------------------------------------------
    # Full 2D inverse transform (orthonormal DCT-III), separable:
    #   First pass  – vertical  (rows)
    #   Second pass – horizontal (cols)
    #
    # src_stride and dst_stride must equal cols.
    -------------------------------------------------------------------------
    function inverse(src, src_stride, dst, dst_stride, work)
    assert rows > 0 and cols > 0

    resize work to (rows * cols)
    m = rows
    n = cols
    work_matrix = work[]

    ---------------------------------------------------------------------
    # Pass 1: Vertical IDCT
    #
    # For each column v:
    #     sums[row] = sum over u: ( src[u,v] * alpha(u) * cos term )
    #
    # Result is stored into work_matrix[row, v].
    ---------------------------------------------------------------------
    for v in 0 .. n-1:
        declare sums[0 .. MAX_SIZE-1] = all zeros

        for u in 0 .. m-1:
            # Skip coefficient if zero
            yU = src[u*src_stride + v]
            if yU == 0:
                continue

            yU = yU * a_col[u]

            for row in 0 .. m-1:
                cU = c_col[u * m + row]
                sums[row] += yU * cU

        for row in 0 .. m-1:
            work_matrix[row * n + v] = sums[row]

    ---------------------------------------------------------------------
    # Pass 2: Horizontal IDCT
    #
    # For each row:
    #     For each output col:
    #         sum over v: ( work[row, v] * alpha(v) * cos term )
    #
    # Result is written into dst[row * dst_stride + col].
    ---------------------------------------------------------------------
    for row in 0 .. m-1:

        row_temp = pointer to work_matrix[row * n]
        row_out  = pointer to dst[row * dst_stride]

        for col in 0 .. n-1:
            s = 0.0

            for v in 0 .. n-1:
                cV = c_row[v * n + col]
                s += (row_temp[v] * a_row[v]) * cV

            row_out[col] = s
```

# Conformance: Accuracy of the DCT Path

Like JPEG, XUASTC LDR does not define the DCT path's floating point math bit for bit. This section states what is exact, what isn't, and the accuracy a decoder is expected to meet.

**Exact (MUST match the reference decoder bit for bit):** the symbol decoding and its [validity rules](#dct-symbols-alphabets-order-and-validity-all-profiles), the [zigzag order](#zigzag-order-generation-all-profiles), the position `(x, y)` of every coefficient, which coefficients use plain and which use deadzone dequantization, the mean weight (`dc_sym * 8` or `dc_sym * 2`), the final rounding rule (`int(w + 0.5)`, clamped to [0,64], applied to whatever value the decoder's IDCT produced), the [0,64] to ISE mapping (`m_val_to_ise`), and where each plane's weights are stored. Every other part of XUASTC LDR (endpoints, modes, partitions, DPCM weights, the [endpoint conversion](XUASTC-LDR-Endpoint-Conversion-for-DPCM-Prediction)) is integer and exact too.

**Not required to be bit-exact:** the 2D IDCT, and the float math that feeds it: [compute_level_scale()](#adaptive-quantization-compute_level_scale) and [get_max_span_len()](#adaptive-quantization-get_max_span_len), the [quant table sampling](#baseline-jpeg-quantization-table-sampling-for-weight-grid-dct) and the dequantization. Any IDCT is allowed (float of any precision, any summation order, with or without fused multiply-add, or integer; direct or factorized) if it meets the accuracy expectation below.

**Accuracy expectation.** A decoder's decoded output of a DCT-coded XUASTC LDR texture (the ASTC blocks decoded to texels) is expected to match the reference decoder's decoded output of the same file with a PSNR of at least about 55 dB. An IDCT that evaluates the orthonormal DCT-III of the [2D IDCT](#2d-idct) section in float32 or better meets this bar with a wide margin; a reduced-precision (for example a short fixed-point) IDCT should be checked against it. PSNR is measured over the whole image: on a very small image (a few blocks), one differing weight weighs much more, so there compare each decoder's PSNR against the source image instead (they are expected to agree within about 0.5 dB).

**Consequence: decoded ASTC blocks are not always bit-identical.** The decoder rounds each reconstructed weight to an integer in [0,64] and then maps it to an ISE weight symbol. Wherever `mean + idct + 0.5` lies within the IDCT's rounding error of an integer, two conforming decoders get [0,64] values that differ by 1. That may change the block's ISE weight symbol by one quantization level (one rank), or not change it at all, depending on where the weight ISE range's rounding boundaries are. So the ASTC blocks transcoded from DCT-coded blocks (and anything derived from them, such as BC7 or other re-encodings) can differ slightly between conforming decoders, while every block that does not use DCT is identical. Two decoders that use the same arithmetic in the same order give identical results. If a decoder computes the quant steps differently from the reference float32 math, a quant step can occasionally differ by 1, and then the weights of that plane can differ by more than one step; this is why decoders should compute the quant steps as described in [compute_level_scale()](#adaptive-quantization-compute_level_scale). These differences never spread to other blocks: no prediction, context or model reads a neighbor's weights (see [Weight Decoding](#weight-decoding)); only a RUN repeats a block, unchanged.

# Note On Adaptive Quantization: The Relationship Between Weight Grid Precision and Texture Masking

In ASTC, every block must fit into exactly 128 bits (or less). That fixed bit budget creates an inherent structural tradeoff: if a block requires multiple subsets, which in turn require additional endpoint parameters and partition information, fewer bits remain for weight precision. As a block's structural complexity increases, weight quantization necessarily becomes coarser, not as an encoder heuristic, but as a direct consequence of fixed bit allocation.

In our encoder, this dynamic is explicit: we enable additional subsets primarily on high-variance blocks with strong gradients, edges, or multiple distinct regions. Subsets improve structural fidelity, but they increase bit pressure on the weight grid and reduce available weight precision. Importantly, these same high-variance regions also exhibit the strongest perceptual masking in natural imagery. As structural complexity increases and weight precision decreases, perceptual sensitivity to quantization error generally decreases as well. *The format’s weight grid bit-allocation pressure and the image’s masking characteristics tend to move in the same direction.*

The Weight Grid DCT stage further reinforces this alignment: When weight precision is low, fine DCT AC coefficients cannot survive requantization back into ASTC’s discrete weight levels. Increasing DCT quantization strength (via the scaling factors in the `g_scale_quant_steps[]` array) prevents the encoder from preserving detail that either the representation cannot express or that would be perceptually masked. Additionally, coarser weight quantization injects noise into the weight grid prior to the DCT, spreading energy into AC coefficients that largely represent quantization noise rather than meaningful structure. Increasing DCT quantization strength prevents the encoder from preserving this noise energy.

In effect, transform-domain precision is matched to the underlying lattice precision of the weight grid, which is a form of adaptive quantization. *Because lattice precision drops as structural complexity rises—and that complexity tends to coincide with stronger masking—the encoder can quantize AC coefficients more aggressively with less perceptually visible impact.*

This behavior is analogous to variance-based adaptive quantization in modern video codecs, where block QP is increased in high-variance regions to exploit texture masking. Here, reduced weight precision under structural complexity leads to stronger AC quantization in much the same way.

This is not simply “quantize more when there is noise.” It is a coordinated interaction between fixed-bit budgets, representational constraints, and emergent perceptual masking behavior.

---

# Reference Implementation Notes (Informative)

This section describes implementation choices in the reference C++ transcoder (`transcoder/basisu_transcoder.cpp`), the independent Rust decoder (`rust/xuastc-dec`, crate `xuastc_dec`), and the C# decoder (`BasisUniversal.XuastcDec`). None of these choices are format requirements.

- **Out-of-range DC symbols (Zstd and hybrid profiles):** none of the C++ transcoder (`decode_block_weights()` / `decode_block_weights_simd()`), Rust decoder (`xuastc-dec`), or C# decoder (`BasisUniversal.XuastcDec`) rejects `dc_sym >= num_dc_levels` (9..15 in `mean0`, 33..255 in `mean1`); all compute `mean_weight = dc_sym / scale` and clamp the final reconstructed weights to `[0, 64]`.
- **Precomputed quant table:** the C++ transcoder precomputes the bilinearly sampled `base` values per block size at initialization (`grid_weight_dct::init()` / `sample_quant_table_precomputed()`) using IEEE-754 float32 math.

## The Reference Transcoder's IDCT

The reference transcoder does not evaluate cosines at decode time. Its IDCT uses precomputed single-precision (float32) basis constants `C_N[k][x]` for transform sizes N = 2..12 (`k` = frequency, `x` = sample index), stored in [transcoder/basisu_idct_simd_tables.h](https://github.com/BinomialLLC/basis_universal/blob/master/transcoder/basisu_idct_simd_tables.h) (matching [transcoder/basisu_idct.h](https://github.com/BinomialLLC/basis_universal/blob/master/transcoder/basisu_idct.h)):

```
alpha(0)   = sqrtf(1.0f / (float)N)
alpha(k>0) = sqrtf(2.0f * (1.0f / (float)N))
angle      = (pi_f * (float)((2*x + 1) * k)) / (2.0f * (float)N)   # pi_f = pi rounded to float32 (3.14159274f)
C_N[k][x]  = 0.0f                                   if (2*x + 1) * k is an odd multiple of N
           = alpha(k) * (float)cos((double)angle)   otherwise (float32 multiply)
```

The 27 entries whose exact value is 0 (cosines of odd multiples of pi/2) are `0.0f`. All 622 other constants equal the formula above: `angle` is rounded to `float32` first (so only 219 of the 622 nonzero entries match full double-precision `alpha` and `angle` evaluation), while `cos` itself is evaluated in `double` and narrowed back to `float32` so all platform `libm` implementations (`glibc`, `UCRT`, `libSystem`, `musl`, `Bionic`) agree to 0 ULP (avoiding the 1-ULP `cosf` divergence at `N = 12`, `(k, x) ∈ {(5, 10), (7, 7)}`).

**IDCT Basis Self-Check Hash (FNV-1a 64-Bit):** To verify all `649` precomputed IEEE-754 `float32` basis constants (`2^2 + 3^2 + ... + 12^2 = 649` entries = `2,596` bytes) before decoding a single DCT block, serialize each `C_N[k][x]` as its 4-byte little-endian IEEE-754 `float32` bit pattern in order `for N in 2..=12: for k in 0..=N-1: for x in 0..=N-1: emit le32(f32_bits(C_N[k][x]))` (`N*N` entries per `N`, `649` total) and compute **standard 64-bit FNV-1a** (offset basis `0xCBF29CE484222325`, prime `0x100000001B3`):
- Expected hash: **`0x9584B56E5C46B7D1`** (matches C++ `basisu_idct_simd_tables.h`, Rust `dct_basis.rs`, and C# `DctBasis.cs` with `0 / 649` ULP diffs). *(Optional plain-ASCII hex companion file in the conformance kit: `spec/tables/idct_basis_f32le.hex.txt`, convertible via `xxd -r -p` → `.bin` → `xxd -i`.)*

The reference transcoder's C++ scalar path ([transcoder/basisu_idct_scalar.h](https://github.com/BinomialLLC/basis_universal/blob/master/transcoder/basisu_idct_scalar.h)), C++ SIMD paths (SSE 4.1 / NEON / WASM SIMD), Rust decoder (`rust/xuastc-dec`), and C# decoder (`BasisUniversal.XuastcDec`) all use the same IEEE-754 float32 sparse outer-product summation order (with FP contraction disabled and `0.0f + ...` signed-zero canonicalization on the first coefficient), mapping zigzag coordinate `(x, y)` directly to vertical frequency **`u = y`** (indexing `C_gh`, `0..grid_h - 1`) and horizontal frequency **`v = x`** (indexing `C_gw`, `0..grid_w - 1`), so all produce bit-for-bit identical outputs across all 87 weight-grid dimensions:

```
// Mapping from zigzag coordinate (x, y) to IDCT frequency indices: u = y (vertical), v = x (horizontal)
out[r][c] = 0.0f for all r in 0..gh-1, c in 0..gw-1
for each nonzero coefficient (u = y, v = x, val), in decode / zigzag order:
    for each r in 0..gh-1:
        s = C_gh[u][r] * val
        for each c in 0..gw-1:
            if first coefficient: out[r][c] = 0.0f + (s * C_gw[v][c])
            else:                 out[r][c] = out[r][c] + (s * C_gw[v][c])
```

An implementation using a different float32 summation order (such as a separable column-then-row pass) may differ in the last bits; a final weight differs by 1 only when `(mean + idct) + 0.5` lands within that rounding difference of an integer. Both orders satisfy the conformance accuracy bar, and any difference remains local to the block (except for RUN copies).
