# `xuastc_proofs` — Lean 4 Formal Proof Suite (14 MVP Tier-A Theorems)

Zero-dependency **Lean 4 (`v4.37.1`)** formalization of 14 core mathematical, safety, and conformance invariants (85 public theorems) from the XUASTC LDR / ASTC LDR / KTX2 specifications (`../spec/*.md`).

- **Optional companion:** Clean-room decoder implementers do **not** need Lean 4 to implement or validate an XUASTC LDR decoder. This suite machine-checks the core integer, bit-layout, bounds, and termination invariants stated in the specifications.
- **Reusable portable proof contracts ([`portable/README.md`](portable/README.md)):** Alongside `XuastcProofs/`, [`portable/`](portable/README.md) (`XuastcLaws`, `141` public theorems + `47` audited definitions + `4` examples, verified independently via `bash proofs/portable/check.sh`) provides reusable Lean 4 contract interfaces and language-agnostic boundary test cases ([`portable/AGENTS.md`](portable/AGENTS.md)) that implementers in **any** language can consult for design guidance or connect to a Lean 4 decoder. The proof packages never replace the required validation gates (`verify.py`).
- **Strict kernel purity:** zero `sorry`, zero `admit`, zero custom `axiom`, zero `native_decide`, zero `Lean.ofReduceBool` / `Lean.trustCompiler` dependencies.
- **Zero external packages:** pure Lean 4 standard library only (no Mathlib).

## Theorem Index

| ID | Specification Citation | Module | Key Proved Theorems |
|---|---|---|---|
| **A1** | `spec/ASTC-LDR-Decode-Notes.md` §4 (*Bilinear Weight-Grid Infill*) & `spec/XUASTC-LDR-Specification.md` §System Header | `XuastcProofs/Astc.lean` | `a1_w11_le_fs`, `a1_w11_le_ft`, `a1_w00_no_underflow`, `a1_weights_sum_16`, `a1_fs_zero_vanish`, `a1_ft_zero_vanish`, `a1_infill_le_64`, `a1_legal_block_sizes_dims`, `a1_boundary_14_block_sizes`, `a1_boundary_14_block_sizes_y`, `a1_clamp_lossless_x`, `a1_clamp_lossless_y` |
| **A2** | `spec/ASTC-LDR-Decode-Notes.md` §5 (*Endpoint Interpolation: Linear `decode_unorm8` vs. sRGB*) | `XuastcProofs/Astc.lean` | `a2_srgb_v14_eq_rounded_unorm8`, `a2_srgb_v14_le_255`, `a2_lin_decode_unorm8_le_255` |
| **A4** | `spec/XUASTC-LDR-Range-Coding.md` §Renormalization (`renorm`) | `XuastcProofs/RangeCoder.lean` | `a4_renorm_steps_le_3`, `a4_renorm_reaches_min_len`, `a4_renormLen_eq_iter3`, `a4_zero_length_fixed_point` |
| **A5** | `spec/XUASTC-LDR-Range-Coding.md` §Mid-Level: Basic Decoding Operations (`get_bit`, `get_bits`) | `XuastcProofs/RangeCoder.lean` | `a5_get_bits_div_nonzero`, `a5_get_bits_valid_range`, `a5_get_bit_binary`, `a5_get_bit_valid_preserves_lt`, `a5_get_bit_odd_boundary_counterexample`, `a5_get_bit_length_nonzero`, `a5_corrupt_get_bits_1_overflow`, `a5_corrupt_get_bits_16_overflow`, `a5_unrenormalized_div_zero_hazard` |
| **A6** | `spec/XUASTC-LDR-Range-Coding.md` §Binary Model (`update_binary_model`) | `XuastcProofs/RangeCoder.lean` | `a6_update_binary_counts_invariant`, `a6_update_binary_prob_bounds`, `a6_update_binary_model_full`, `a6_fixup_necessity_witness` |
| **A7** | `spec/XUASTC-LDR-Range-Coding.md` §Multi-Symbol Model (`update_multi_model`) | `XuastcProofs/RangeCoder.lean` | `a7_halve_length`, `a7_halve_pos`, `a7_halve_sum_strictly_decreases`, `a7_halveLoop_postcondition`, `a7_scale_mul_ge_65536`, `a7_cum_sym_freqs_strictly_increasing` |
| **A10** | `spec/XUASTC-LDR-Specification.md` §Block Decoding / Command Decoding Rules / RUN Command | `XuastcProofs/Bitstream.lean` | `a10_mode_byte_exact_partition`, `a10_mode_byte_exhaustive`, `a10_mode_byte_pairwise_disjoint`, `a10_classify_iff`, `a10_run_len_bounds`, `a10_run_len_surjective`, `a10_reuse_index_bounds` |
| **A11** | `spec/XUASTC-LDR-Specification.md` §Zstd Side Section Content Sizes and Size Bound *(plus optional RFC 8878 §3.1.1.1 arithmetic lemmas; decoders should use an off-the-shelf Zstd library's standard public API rather than hand-parsing Zstd headers)* | `XuastcProofs/Bitstream.lean` | `a11_zstd_window_size_iff_wl27`, `a11_zstd_window_size_iff`, `a11_zstd_window_log27_pitfall`, `a11_zstd_fcs_offset_bounds`, `a11_zstd_fcs_unknown_iff`, `a11_zstd_fcs_1byte_2byte_non_overlap`, `a11_zstd_and_hybrid_budgets` |
| **A14** | `spec/XUASTC-LDR-Stripes.md` §Syntax 5 (*Offset table*, canonical LEB128 varint) | `XuastcProofs/Container.lean` | `a14_encode_len_bounds`, `a14_decode_encode`, `a14_encode_decode`, `a14_decode_injective`, `a14_rejects_noncanonical_and_overflow`, `a14_prefix_decode_encode`, `a14_prefix_split` |
| **A15** | `spec/XUASTC-LDR-Stripes.md` §Syntax 4 & §Syntax 5 (*Exact consumption*) | `XuastcProofs/Container.lean` | `a15_bytes_fetched_eq_closed_form`, `a15_exact_consumption_iff`, `a15_exact_consumption_vpb_1_2_4_8` |
| **A16** | `spec/XUASTC-LDR-Stripes.md` §The Seam Rule (`R = 4 / gcd(bh, 4)`) | `XuastcProofs/Container.lean` | `a16_seam_multiple_bounds`, `a16_seam_multiple_divides`, `a16_seam_multiple_minimal`, `a16_seam_multiple_astc_heights` |
| **A18** | `spec/Shader-and-In-Loop-Deblocking.md` §Two Ways to Deblock (*The CPU filter, exactly*) | `XuastcProofs/Deblocking.lean` | `a18_corner_le_255`, `a18_edge_le_255`, `a18_corner_float32_eq_int`, `a18_corner_pixels_float32_eq_int` |
| **A19** | `spec/XUASTC-LDR-Container-and-KTX2.md` §Normative Container and Validation Limits & §Key/Value Data | `XuastcProofs/Container.lean` | `a19_ktx2_u64_bounds_iff`, `a19_ktx2_naive_u64_add_unsound`, `a19_ktx2_level_count_le_15`, `a19_ktx2_level_count_max_tight`, `a19_kvd_padding_4byte_align` |
| **A20** | `spec/XUASTC-LDR-Endpoint-Conversion-for-DPCM-Prediction.md` §Bit transfer, §`decode_endpoints()`, §`blue_contract_enc()`, §`pack_base_offset()` | `XuastcProofs/Endpoints.lean` | `a20_bit_transfer_dec_bounds`, `a20_bit_transfer_enc_bounds`, `a20_bit_transfer_dec_enc`, `a20_bit_transfer_enc_dec_even`, `a20_bit_transfer_enc_dec_general`, `a20_blue_contract_floor_vs_trunc`, `a20_blue_contract_roundtrip_unclamped`, `a20_blue_contract_enc_dec_when_unclamped`, `a20_pack_base_offset_zero_sum`, `a20_pack_base_offset_nudge_valid` |

## Building & Auditing

Requires Lean `v4.37.1` (`elan` / `lake` on `PATH`):

```bash
bash proofs/check.sh
```

`proofs/check.sh` runs `lake build` and fail-closed axiom verification on all `85` public theorems in `XuastcProofs/AxiomAudit.lean`. To confirm clean rebuild timing and zero warnings:

```bash
lake clean && time lake build
```
