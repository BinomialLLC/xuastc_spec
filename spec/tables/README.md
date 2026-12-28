# Machine-Readable Spec Data Tables (Plain ASCII Hex)

These optional plain-ASCII `.hex.txt` files mirror the non-trivial data tables published in the Markdown specifications ([XUASTC LDR Specification v3.0](../XUASTC-LDR-Specification.md) Appendices 1–3, [XUASTC LDR - Weight Grid DCT](../XUASTC-LDR-Weight-Grid-DCT.md), and [XUASTC LDR - Stripes](../XUASTC-LDR-Stripes.md)) so implementers and agents can convert them directly into binary blobs or C/Rust/C#/Python arrays using standard Unix tools without scraping Markdown. All original tables remain intact in the Markdown specs.

| File | Source Spec | Decoded Size | Layout | Standard FNV-1a 64-Bit |
|---|---|---:|---|---|
| `appendix1_partition_seeds_u16le.hex.txt` | `Spec v3.0` Appendix 1 | `31,980` B | 28 tables (`4x4`..`12x12`, `_p2` then `_p3`), `uint16_t` little-endian | `0x1A87FC05B8555531` |
| `appendix1_partition_seed_counts.tsv` | `Spec v3.0` Appendix 1 | 1 header + 28 data rows (`196` B derived index) | TSV `(block_size, num_subsets, count, byte_offset, byte_length)` — decoded byte offsets into the file above (import directly rather than hand-transcribing) | `0x7919FB5FFFA79271` (derived index) |
| `appendix2_astc_cfg_table.hex.txt` | `Spec v3.0` Appendix 2 | `30,933` B | `s_astc_cfg_table[]` (`10,311 × 3` raw bytes, little-endian 24-bit entries) | `0x8370E037E598AFB0` |
| `appendix3_reuse_xy_deltas.hex.txt` | `Spec v3.0` Appendix 3 | `64` B | `g_reuse_xy_deltas[32]` (`32 × (int8_t x, int8_t y)` two's-complement bytes) | `0xAD1C5ED81CE55B1D` |
| `idct_basis_f32le.hex.txt` | `Weight-Grid-DCT` | `2,596` B | `649` IEEE-754 `float32` LE constants (`N = 2..12`, `k = 0..N-1`, `x = 0..N-1`) | `0x9584B56E5C46B7D1` |
| `priming_prior_weights_u16le.hex.txt` | `Stripes` §The Prior Tables | `188` B | `g_prior_weights[94]` (`94 × uint16_t` little-endian) | `0x0C1BFD9549D99B63` |

## Reading `.hex.txt` Files (Python or Standard Unix Tools)

In Python (zero dependencies):

```python
from pathlib import Path
cfg_bytes = bytes.fromhex(Path("appendix2_astc_cfg_table.hex.txt").read_text())
assert len(cfg_bytes) == 30933
```

Or convert plain hex text → raw binary (`.bin`) → C byte array via `xxd`:

```sh
# 1. Convert plain hex text to raw binary (.bin)
xxd -r -p appendix2_astc_cfg_table.hex.txt appendix2_astc_cfg_table.bin

# 2. Emit a ready-to-compile C byte array
xxd -i appendix2_astc_cfg_table.bin > appendix2_astc_cfg_table.inc

# Same for the other tables:
xxd -r -p appendix1_partition_seeds_u16le.hex.txt appendix1_partition_seeds_u16le.bin
xxd -r -p appendix3_reuse_xy_deltas.hex.txt       appendix3_reuse_xy_deltas.bin
xxd -r -p idct_basis_f32le.hex.txt                idct_basis_f32le.bin
xxd -r -p priming_prior_weights_u16le.hex.txt     priming_prior_weights_u16le.bin
```

Verify all 6 files against the Markdown specs and FNV-1a hashes at any time with:

```sh
python verify.py --verify-tables
```

Every `.hex.txt` file is pure ASCII lowercase hex with LF line endings and contains zero source code.
