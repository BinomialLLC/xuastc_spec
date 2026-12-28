# XUASTC LDR reusable proof library

This optional companion to the specification gives implementers mathematical conditions they can prove or test. It contains no decoder, corpus, reference outputs or dependencies on another implementation. The specification governs format behavior. A theorem applies only under the hypotheses in its statement.

**Importing the library certifies nothing about a new decoder by itself.** A decoder can import every module and reject every input. To claim a guarantee, connect the relevant definitions to the actual program and prove its obligations. See [the agent instructions](AGENTS.md) and [the evidence report](IMPLEMENTATION_REPORT.md).

## Check the distribution

Keep this directory intact at `proofs/portable/`, alongside the existing upstream proofs. The two packages have independent module names and builds. From the specification root with Bash, Python 3 and the pinned Lean 4.37.1 installed, run

```sh
bash proofs/portable/check.sh
```

The script changes to the package directory and uses `lean` on PATH (or the local pin via elan). Check the version it prints. It builds all eleven modules, the umbrella import and four example theorems, treating warnings as errors. It writes compiled objects and two axiom reports to `build/` inside this package. For a read-only spec checkout, set `LAW_BUILD` to an absolute writable output directory dedicated to this toolchain. Use separate directories for different Lean versions.

[inventory.txt](inventory.txt) pins the source file, kind and fully qualified name of each of the 141 public library theorems and 47 public definitions, plus four example theorems and four example definitions. This includes proof-carrying definitions such as `Span.sub`, `StripeLayoutSpec.span`, `StripeLayoutSpec.stripeLayoutOfCounts`, `packedCursor`, `SymbolTable.scaled`, `SymbolTable.scaledCumTable`, `BundleSpec.bundleOfCheck`, and `RankSpec.rankOfCheck`. All original library theorems remain included. The check rejects inventory drift, missing imports, unexpected audit output and dependencies beyond `propext`, `Classical.choice` and `Quot.sound`. Inspect `axioms.log` and `examples-axioms.log` in the selected build directory.

The inventory scanner supports this package's source style. Use a single declaration header beginning with `theorem`, `def` or `abbrev`, named namespaces and balanced sections. Keep attributes on separate lines. It is a review aid with a pinned target list and limited syntax support. Review inventory changes alongside declaration changes. Keeping a name while weakening its statement still needs human review. The audit checks logical dependencies. It cannot establish correspondence to the spec or the native executable.

## Use from a Lean project

Add this directory as a local Lake dependency. For example, if the implementation project is one directory below the specification root, append these lines to its `lakefile.toml` and adjust the relative path as needed.

```toml
[[require]]
name = "xuastc_laws"
path = "../proofs/portable"
```

Use a writable copy for Lake if the original tree must stay read-only. Run `lake update xuastc_laws` in the consuming project. Import `XuastcLaws` or a single module such as `XuastcLaws.Cursor`. The package uses Lean's Init library. It does not need mathlib. The optional `lake build` target builds the library only. Run `check.sh` for examples and audit coverage.

## Start with an exact fit

[Examples.lean](Examples.lean) models a cursor with a capacity of 16, a position of 9 and a request for 7. The only correct successful result is 16.

* `advance_certified` proves that a subtraction-based guard returns exactly the required position on every legal request and rejects illegal requests.
* `strict_is_sound` proves that every success of a strict guard is correct. Yet `strict_fails_contract` proves that guard fails the full contract because it rejects the exact fit.
* `wide_certified` transfers a certificate to a different expression using equality on **all** requests. Tests on a sample would leave the transfer open.

In your own project, replace the toy request with your real input and state. Keep the reference relation independent of the code being checked. Model observable error distinctions explicitly if they matter. Converting errors to `none` loses the reason for failure.

## Choose a starting point

All module links below are relative to this package. Names live under `XuastcLaws`.

| Module | What the implementer supplies | Reusable result |
| --- | --- | --- |
| [Refinement](XuastcLaws/Refinement.lean) | Independent domain and result relation, success and acceptance proofs | `Contract.Implements.agree` for deterministic results, `Contract.compose` with stage compatibility |
| [Cursor](XuastcLaws/Cursor.lean) | Successful read semantics and bounds, legal alphabet sizes | `BitCursorSpec.conservation`, disjoint reads, `Truncated.roundtrip` and uniqueness |
| [Layout](XuastcLaws/Layout.lean) | Bounded spans, ordered offsets with sentinels, live stripe-local coordinates | `StripeLayoutSpec.covers_unique` and `disjoint`, `BlockPredictorSpec.distinct` for live slots |
| [Raster](XuastcLaws/Raster.lean) | Positive row-bounded emissions, byte increment and a complete trace | `RasterSpec.within_row`, progress, exact block and byte totals, command count upper bound, gamma limits |
| [Range](XuastcLaws/Range.lean) | Normalized interval and guard, strictly increasing cumulative boundaries and search bounds | Guarded `get_bit` preservation, odd-interval boundary, positive divisor, direct remainder, `SymbolTable.scaled_search` and uniqueness |
| [Adaptation](XuastcLaws/Adaptation.lean) | Count bounds and update schedule hypotheses | Halving support, rounding cost, `one_halving` and binary update invariants |
| [Packing](XuastcLaws/Packing.lean) | Full bundle inverse and tail widths, bounded fields with total width 128 *(note: kernel-checking 243-entry trit or 125-entry quint `BundleSpec.bundleOfCheck` certificates via `decide` typically needs `set_option maxRecDepth 100000`)* | `BundleSpec.short_inverse`, canonicalization with minimality, `Fields.physical_roundtrip` |
| [Reversal](XuastcLaws/Reversal.lean) | Width and input bound | `mirror_fits` and `mirror_inverse` |
| [Quantization](XuastcLaws/Quantization.lean) | Rank laws, nonzero modulus, nearest-value and tie conditions | `RankSpec.left_inverse`, `dpcm_inverse` and deterministic nearest choice |
| [Endpoints](XuastcLaws/Endpoints.lean) | Signed arithmetic and branch conditions | Symmetry, tie behavior, scale bounds and `early_clamp_witness` |
| [Transform](XuastcLaws/Transform.lean) | Scan limits, per-step arithmetic equivalence, pixel bounds | Sparse and DC bounds, `Arithmetic.pointwise` in the stated order, crop and filter bounds |

For example, `RasterSpec.room` is a local obligation. Show that the actual command checks the remaining columns. Then `within_row` locates *every* emitted block in that row. To use `complete` also show that the actual execution induces a `Suffix` ending at the exact raster limit. Neither result establishes pixel values. Likewise, `Arithmetic.pointwise` preserves a specified operation order. Floating-point rounding, compiler contraction and the choice of constants require separate evidence.

## Using another language

Use the same conditions as design and test guidance. Translate each premise into a guard or a documented precondition, each conclusion into an assertion or an independent oracle, and each boundary into paired tests. [AGENTS.md](AGENTS.md) gives concrete cases. Record the results as tested unless a machine-checked proof connects those conditions to your implementation. Run the validation gates below, including malformed-input checks.

## Conformance and bit-exactness

Follow `DECODER_INSTRUCTIONS.md` sections 4–5 in the spec distribution. Report results separately for checked Debug and Release builds, including `verify.py --astc-unit`, the full positive corpus and `--invalid`.

* **Tier 1 conformance.** Non-DCT ASTC files must be byte-exact. For DCT levels, check the required structure and exact non-weight fields as well as the decoded image criterion. The verifier defaults to PSNR ≥ 55 dB for both DCT RGBA and deblocked output. Apply the documented non-DCT pixel rules. A passing PSNR alone cannot establish conformance.
* **Tier 2 bit-exact goal.** Run `--strict` as well. Require zero differences in ASTC bytes and decoded image channels, including DCT cases. PNG compression bytes are outside that comparison. State the reference precision, constants, operation order and rounding policy for this stronger target.

Record which cases **must be accepted**, **must be rejected** or **allow a policy choice**. For a two-sided `Contract` choose a specific permitted policy, then justify that policy separately. For example, a decoder may reject or tolerate out-of-range DC symbols in hybrid or full Zstd input. Never infer mandatory rejection from an encoder restriction alone. Specify exact consumption by syntax and section. A legacy profile can permit unread trailing bytes where a striped profile requires complete consumption.

## Range and RUN obligations

`RangeDecoderSpec.get_bit_inside_iff` characterizes the exact condition for a strict residual before renormalization. For `h = length / 2` rounded down, the caller needs `value < 2*h`. The range-coding specification gives this encoder guarantee for valid streams. The library proves the decoder implication and the single-byte renormalization case. It does not prove the encoder, carry propagation or flush logic. `get_bit_boundary` describes the only failing position for an initially in-range value. The alternate non-conformant-input policy using wrapping arithmetic needs its own proof, since `inside` can then fail.

`RunSpec` adds the 1–64 length, noninitial position and row limit to generic raster accounting. `RunSpec.source` locates an earlier block, including the above-row case. The implementation must still prove the mode-to-length mapping, the copied contents and trial index, and that no extra mode or side data was consumed. See the boundary tests in [AGENTS.md](AGENTS.md).

## How this fits the existing spec proofs

Use the IDs in [the parent proof suite's theorem index](../README.md#theorem-index) to find related results. The correspondences below are reading guidance. The portable modules neither import the parent package nor automatically establish its hypotheses.

| Spec document under `spec/` | Existing IDs | How to combine the evidence |
| --- | --- | --- |
| `XUASTC-LDR-Range-Coding.md` | A4–A7 | Use A4 to justify normalization and A5 to check the direct guard. Use A6 and A7 for count and cumulative-frequency properties. Connect the actual cumulative table to `SymbolTable`, including the unrounded final boundary. Prove that the real search follows the modeled search or returns the unique selected interval. |
| `XUASTC-LDR-Specification.md` | A10, A11 | Use the command partition and length results before proving `RasterSpec.room`. A legal encoded length may still exceed the remaining columns. Check declared decompressed sizes independently of cursor bounds (query declared Zstd sizes via your Zstd library's standard public API; do not hand-parse RFC 8878 headers). |
| `XUASTC-LDR-Stripes.md` | A14–A16 | Verify canonical offset parsing, ordering, terminal offset and the seam rule. Apply layout coverage to spans and cursor conservation to actual reads. Check required padding separately from byte consumption. |
| `XUASTC-LDR-Container-and-KTX2.md` | A19 | Apply fixed-width bounds before converting fields to natural numbers. Compose level and section spans only after checking each relative extent. |
| `ASTC-Physical-Packing-Guide.md` | — | Sections 3, 5 and 6 give layout, range and BISE rules. Establish actual widths, table inverses and interleaving. Use reversal on the weight field with its precise width. |
| `ASTC-LDR-Decode-Notes.md` | A1, A2 | Use the infill and interpolation results after proving that unpacked weights, dimensions and endpoints satisfy their bounds. Preserve the requested transfer mode. |
| `XUASTC-LDR-Endpoint-Conversion-for-DPCM-Prediction.md` | A20 | Combine the signed transfer and contraction results with the endpoint tie, clamping and rank-domain lemmas. Check each alternative branch separately. |
| `XUASTC-LDR-Weight-Grid-DCT.md` and `XUASTC-LDR-Arithmetic-Profile.md` | — | Prove that sparse scan order matches the supplied coefficient stream. Connect the arithmetic operations to the required precision before using pointwise accumulation. |
| `Shader-and-In-Loop-Deblocking.md` | A18 | Use A18 for the specified corner rounding and the pixel lemmas for bounded neighborhoods and output indexing. Validate which pixel values are read before updates. |
