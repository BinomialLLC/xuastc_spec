import XuastcProofs

/-!
# Kernel Axiom Audit for All 85 Public Tier-A Theorems

Runs `#print axioms` on every public theorem across all 6 modules (`Astc`, `RangeCoder`,
`Bitstream`, `Container`, `Deblocking`, `Endpoints`) to certify strict kernel purity:
only standard Lean axioms (`propext`, `Classical.choice`, `Quot.sound`, or none) —
zero `sorryAx`, zero `Lean.ofReduceBool`, zero `Lean.trustCompiler`, zero custom axioms.
-/

-- Astc.lean (A1, A2)
#print axioms XuastcProofs.Astc.a1_w11_le_fs
#print axioms XuastcProofs.Astc.a1_w11_le_ft
#print axioms XuastcProofs.Astc.a1_w00_no_underflow
#print axioms XuastcProofs.Astc.a1_weights_sum_16
#print axioms XuastcProofs.Astc.a1_fs_zero_vanish
#print axioms XuastcProofs.Astc.a1_ft_zero_vanish
#print axioms XuastcProofs.Astc.a1_infill_le_64
#print axioms XuastcProofs.Astc.a1_legal_block_sizes_dims
#print axioms XuastcProofs.Astc.a1_boundary_14_block_sizes
#print axioms XuastcProofs.Astc.a1_boundary_14_block_sizes_y
#print axioms XuastcProofs.Astc.a1_clamp_lossless_x
#print axioms XuastcProofs.Astc.a1_clamp_lossless_y
#print axioms XuastcProofs.Astc.a2_srgb_v14_eq_rounded_unorm8
#print axioms XuastcProofs.Astc.a2_srgb_v14_le_255
#print axioms XuastcProofs.Astc.a2_lin_decode_unorm8_le_255

-- RangeCoder.lean (A4, A5, A6, A7)
#print axioms XuastcProofs.RangeCoder.a4_renorm_steps_le_3
#print axioms XuastcProofs.RangeCoder.a4_renorm_reaches_min_len
#print axioms XuastcProofs.RangeCoder.a4_renormLen_eq_iter3
#print axioms XuastcProofs.RangeCoder.a4_zero_length_fixed_point
#print axioms XuastcProofs.RangeCoder.a5_get_bits_div_nonzero
#print axioms XuastcProofs.RangeCoder.a5_get_bits_valid_range
#print axioms XuastcProofs.RangeCoder.a5_get_bit_binary
#print axioms XuastcProofs.RangeCoder.a5_get_bit_valid_preserves_lt
#print axioms XuastcProofs.RangeCoder.a5_get_bit_odd_boundary_counterexample
#print axioms XuastcProofs.RangeCoder.a5_get_bit_length_nonzero
#print axioms XuastcProofs.RangeCoder.a5_corrupt_get_bits_1_overflow
#print axioms XuastcProofs.RangeCoder.a5_corrupt_get_bits_16_overflow
#print axioms XuastcProofs.RangeCoder.a5_unrenormalized_div_zero_hazard
#print axioms XuastcProofs.RangeCoder.a6_update_binary_counts_invariant
#print axioms XuastcProofs.RangeCoder.a6_update_binary_prob_bounds
#print axioms XuastcProofs.RangeCoder.a6_update_binary_model_full
#print axioms XuastcProofs.RangeCoder.a6_fixup_necessity_witness
#print axioms XuastcProofs.RangeCoder.a7_halve_length
#print axioms XuastcProofs.RangeCoder.a7_halve_pos
#print axioms XuastcProofs.RangeCoder.a7_halve_sum_strictly_decreases
#print axioms XuastcProofs.RangeCoder.a7_halveLoop_postcondition
#print axioms XuastcProofs.RangeCoder.a7_scale_mul_ge_65536
#print axioms XuastcProofs.RangeCoder.a7_cum_sym_freqs_strictly_increasing

-- Bitstream.lean (A10, A11)
#print axioms XuastcProofs.Bitstream.a10_mode_byte_exact_partition
#print axioms XuastcProofs.Bitstream.a10_mode_byte_exhaustive
#print axioms XuastcProofs.Bitstream.a10_mode_byte_pairwise_disjoint
#print axioms XuastcProofs.Bitstream.a10_classify_iff
#print axioms XuastcProofs.Bitstream.a10_run_len_bounds
#print axioms XuastcProofs.Bitstream.a10_run_len_surjective
#print axioms XuastcProofs.Bitstream.a10_reuse_index_bounds
#print axioms XuastcProofs.Bitstream.a11_zstd_window_size_iff_wl27
#print axioms XuastcProofs.Bitstream.a11_zstd_window_size_iff
#print axioms XuastcProofs.Bitstream.a11_zstd_window_log27_pitfall
#print axioms XuastcProofs.Bitstream.a11_zstd_fcs_offset_bounds
#print axioms XuastcProofs.Bitstream.a11_zstd_fcs_unknown_iff
#print axioms XuastcProofs.Bitstream.a11_zstd_fcs_1byte_2byte_non_overlap
#print axioms XuastcProofs.Bitstream.a11_zstd_and_hybrid_budgets

-- Container.lean (A14, A15, A16, A19)
#print axioms XuastcProofs.Container.a14_encode_len_bounds
#print axioms XuastcProofs.Container.a14_decode_encode
#print axioms XuastcProofs.Container.a14_encode_decode
#print axioms XuastcProofs.Container.a14_decode_injective
#print axioms XuastcProofs.Container.a14_rejects_noncanonical_and_overflow
#print axioms XuastcProofs.Container.a14_prefix_decode_encode
#print axioms XuastcProofs.Container.a14_prefix_split
#print axioms XuastcProofs.Container.a15_bytes_fetched_eq_closed_form
#print axioms XuastcProofs.Container.a15_exact_consumption_iff
#print axioms XuastcProofs.Container.a15_exact_consumption_vpb_1_2_4_8
#print axioms XuastcProofs.Container.a16_seam_multiple_bounds
#print axioms XuastcProofs.Container.a16_seam_multiple_divides
#print axioms XuastcProofs.Container.a16_seam_multiple_minimal
#print axioms XuastcProofs.Container.a16_seam_multiple_astc_heights
#print axioms XuastcProofs.Container.a19_ktx2_u64_bounds_iff
#print axioms XuastcProofs.Container.a19_ktx2_naive_u64_add_unsound
#print axioms XuastcProofs.Container.a19_ktx2_level_count_le_15
#print axioms XuastcProofs.Container.a19_ktx2_level_count_max_tight
#print axioms XuastcProofs.Container.a19_kvd_padding_4byte_align

-- Deblocking.lean (A18)
#print axioms XuastcProofs.Deblocking.a18_corner_le_255
#print axioms XuastcProofs.Deblocking.a18_edge_le_255
#print axioms XuastcProofs.Deblocking.a18_corner_float32_eq_int
#print axioms XuastcProofs.Deblocking.a18_corner_pixels_float32_eq_int

-- Endpoints.lean (A20)
#print axioms XuastcProofs.Endpoints.a20_bit_transfer_dec_bounds
#print axioms XuastcProofs.Endpoints.a20_bit_transfer_enc_bounds
#print axioms XuastcProofs.Endpoints.a20_bit_transfer_dec_enc
#print axioms XuastcProofs.Endpoints.a20_bit_transfer_enc_dec_even
#print axioms XuastcProofs.Endpoints.a20_bit_transfer_enc_dec_general
#print axioms XuastcProofs.Endpoints.a20_blue_contract_floor_vs_trunc
#print axioms XuastcProofs.Endpoints.a20_blue_contract_roundtrip_unclamped
#print axioms XuastcProofs.Endpoints.a20_blue_contract_enc_dec_when_unclamped
#print axioms XuastcProofs.Endpoints.a20_pack_base_offset_zero_sum
#print axioms XuastcProofs.Endpoints.a20_pack_base_offset_nudge_valid
