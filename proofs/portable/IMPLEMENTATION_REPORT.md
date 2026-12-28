# Implementation evidence report

Copy this template into the implementation project. Replace each prompt with evidence for the reviewed revision. Keep open rows visible. Split rows when only some profiles or paths have evidence.

## Reproduction

* Implementation revision, source paths and entry points
* Specification revision, portable package revision and table digests
* OS, architecture, language and proof toolchain versions
* Build commands and flags, including floating-point options
* Checked Debug and Release results for `--astc-unit`, the full positive corpus and `--invalid`, with separate Tier 1 and Tier 2 results
* Validation commands, corpus revision, seeds, expected and actual output hashes
* Proof commands, axiom reports, external libraries and unverified components

## Status definitions

**Connected** means a machine-checked theorem names the actual program or reaches it by proved equivalence. State its exact domain. Give the proof that establishes required premises for the claimed callers.

**Conditional** means a checked result still needs an implementation link or a premise for the claim being reported. Identify the missing step. Record any tests separately.

**Tested only** means executable evidence is available for the stated cases. Include counts, failures and skipped cases. Exhaustive testing of a finite table is valuable evidence. Identify the connection between that table and the running code.

**Open** means the claim still needs evidence. Explain what remains to be done. Use “out of scope” only with a reason and the affected profile.

## Claim inventory

| Claim and spec section | Function and domain | Status | Evidence and reproduction command | Missing premises or limitations |
| --- | --- | --- | --- | --- |
| Container and stripe bounds | | Open | | |
| Bit values, advancement and stream isolation | | Open | | |
| Range updates and symbol selection | | Open | | |
| Adaptive counts and rescaling | | Open | | |
| Predictor lifetime and stripe reset | | Open | | |
| RUN length, progress and output size | | Open | | |
| Packing, tails and canonical codes | | Open | | |
| Quantization, rank and endpoint choices | | Open | | |
| DCT, filters, rounding and crop | | Open | | |
| Consumption per syntax and section, final markers | | Open | | |
| Acceptance of valid input | | Open | | |
| Mandatory malformed-input rejections | | Open | | |
| Permitted policy choices and selected behavior | | Open | | |
| Tier 1 conformance, exact non-DCT ASTC, DCT structure, non-weight fields and image checks (default DCT PSNR ≥ 55 dB) | | Open | | |
| Tier 2 `--strict`, zero differences in ASTC bytes and decoded image channels | | Open | | |

## Review summary

1. Which guarantees connect to the actual code? State whether each covers success only or also acceptance, rejection and termination.
2. Which properties have tests only? List corpus totals by profile and all discrepancies. Distinguish intermediate checks from final byte comparisons.
3. Which claims remain conditional or open? Name the smallest missing proof, adapter, test or specification clarification.

A useful example for the toy program in `Examples.lean` is “Connected for cursor movement on all natural-number requests by `XuastcExamples.advance_certified`. The contract covers success and rejection. Byte extraction and machine-integer overflow remain outside its scope.”
