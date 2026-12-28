# Extended Synthetic XUASTC LDR Stress Corpus (Optional)

This directory contains an optional, 100% synthetic Apache-2.0 XUASTC LDR `.ktx2`
conformance stress corpus intended for high-volume decoder validation beyond the
64-case primary conformance corpus (`corpus/ktx2/`) and the 2,464-case compact
synthetic corpus (`corpus/synthetic_stress/`).

## Summary

- **Scale:** `10,000` `.ktx2` files (`23,186` decoded images, `1,239,993` ASTC blocks) across 10 sharded ZIP archives (`1,000` files per shard).
- **Footprint:** `14.83 MiB` across `shards/shard_00.zip`..`shard_09.zip` + `2.61 MiB` across `shards/shard_00.tsv.gz`..`shard_09.tsv.gz` (`17.44 MiB` total).
- **Coverage:** **`267 / 267` (100.0%, `0` zero-count buckets)** in `xuastc_gen --analyze` on **`shard_00` alone** AND across **all 10 shards combined** (see `coverage_report.json`).
- **Bit-exact cross-validation:** All `10,000` files (`23,186` images) are **3-way bit-exact SHA-256 verified** (`0` mismatches) across the official C++ (`basisu_transcoder`), Rust (`xuastc-dec`), and C# (`BasisUniversal.XuastcDec`) decoders.

## Shard Layout

All case IDs are globally unique across shards (`s00_c0001_...` through `s09_c1000_...`).
Each `shards/shard_NN.zip` archive is paired with a 20-column reference hash table
`shards/shard_NN.tsv.gz` using the same column schema as `corpus/synthetic_stress/hashes.tsv`.

| Shard | Seed | Regime | Noise | Files | Images | Blocks | `.zip` Size | `.tsv.gz` Size | Coverage |
|---|---:|---|---:|---:|---:|---:|---:|---:|---:|
| `shard_00` | `100001` | `all` | auto | 1,000 | 2,401 | 176,083 | 1.89 MiB | 275.8 KiB | **267 / 267** |
| `shard_01` | `100002` | `all` | auto | 1,000 | 2,433 | 177,059 | 1.91 MiB | 279.5 KiB | **267 / 267** |
| `shard_02` | `100003` | `all` | auto | 1,000 | 2,301 | 174,100 | 1.86 MiB | 266.1 KiB | **267 / 267** |
| `shard_03` | `100004` | `all` | auto | 1,000 | 2,070 | 167,869 | 1.79 MiB | 242.3 KiB | **267 / 267** |
| `shard_04` | `100005` | `low` | `15` | 1,000 | 2,266 | 85,408 | 825.8 KiB | 262.3 KiB | 250 / 267 |
| `shard_05` | `100006` | `low` | `15` | 1,000 | 2,194 | 89,809 | 860.1 KiB | 257.7 KiB | 250 / 267 |
| `shard_06` | `100007` | `high` | `85` | 1,000 | 2,220 | 91,526 | 1.61 MiB | 257.5 KiB | 250 / 267 |
| `shard_07` | `100008` | `high` | `85` | 1,000 | 2,509 | 91,345 | 1.63 MiB | 284.4 KiB | 250 / 267 |
| `shard_08` | `100009` | `mixed` | `50` | 1,000 | 2,333 | 90,251 | 1.21 MiB | 268.6 KiB | 250 / 267 |
| `shard_09` | `100010` | `mixed` | `50` | 1,000 | 2,459 | 96,543 | 1.28 MiB | 281.9 KiB | 250 / 267 |
| **Total** | `100001..100010` | mixed | — | **10,000** | **23,186** | **1,239,993** | **14.83 MiB** | **2.61 MiB** | **267 / 267** |

## Usage

`verify_extended.py` uses Python 3 stdlib only (zero external dependencies).

```bash
# 1. Verify integrity of all 10 shard archives and TSV tables
python corpus/extended_stress/verify_extended.py --verify-archive

# 2. Fast full-coverage check on shard_00 alone (1,000 files, 267/267 buckets)
python corpus/extended_stress/verify_extended.py --shard 0 --cmd "my_decoder {input} {out_dir}" --jobs 8 --strict --summary

# 3. Verify a batch hasher's TSV against all 10,000 files
python corpus/extended_stress/verify_extended.py --all --tsv candidate_hashes.tsv --strict --summary

# 4. Verify a subset of shards or a single block size / syntax
python corpus/extended_stress/verify_extended.py --shard 0,1 --block-size 6x6 --syntax 4 --cmd "my_decoder {input} {out_dir}" --summary

# 5. Extract shard_00 .ktx2 files to a working directory
python corpus/extended_stress/verify_extended.py --shard 0 --extract /tmp/xuastc_shard00
```

## License

Apache License 2.0 (see repository root `LICENSE`).
