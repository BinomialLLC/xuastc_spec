# Instructions for implementers using the portable proofs

Use the normative specification, its validation machinery and its clean-room restrictions. Keep your own decoder, proof adapters and completed report in your implementation project. Use this package as a read-only reference when working in a shared specification tree.

## What to deliver

Give the reviewer a copy of [IMPLEMENTATION_REPORT.md](IMPLEMENTATION_REPORT.md) filled in for the exact revision and configuration tested. Separate the guarantees you **connected to the code**, those you **only tested**, and those **still open**. Mark conditional guarantees explicitly. A passing build of this package alone is evidence about the library only.

1. Choose one independently meaningful claim. Name the spec section, function, profile, inputs, initial state, success result, error behavior and observable final state.
2. State the premises precisely. Distinguish internal invariants from input preconditions on raw input bytes. Explain where each precondition is established and how out-of-domain input is handled.
3. Connect your implementation using the instructions below. Keep claims small enough that a reviewer can see the actual function and the exact conclusion.
4. Run the required Debug and Release gates for every supported profile, including `--astc-unit`, the full positive corpus and `--invalid`. Report Tier 1 and the separate Tier 2 `--strict` comparison as described in [README.md](README.md). Report byte mismatches and failure cases separately. For failures preserve the vector ID, first differing offset, expected and actual values or errors, and reproduction command.
5. Update the report when a function, compiler flag, table or specification version changes. Record evidence for each affected path, including optimized paths.

## Lean implementations

* Put adapters in your project. Define each transition in terms of the real function, for example a successful state transition carrying the actual result and updated state. Do not define success as the property you want to prove.
* Separate mandatory acceptance, mandatory rejection and optional behavior. Document the chosen policy for optional cases. For a full acceptance claim define an independent `Contract` and prove `S.Implements run` for the exact function. Prove `sound` on every success and `complete` for every valid input. A proof that assumes success alone cannot rule out rejecting all valid inputs. See [Examples.lean](Examples.lean).
* Prove the hypotheses of each interface. For `BitCursorSpec` prove movement, capacity preservation, bounds and value width. For `BundleSpec` prove the full inverse and every tail bound. For `RasterSpec` show how execution yields the required trace. Give a separate proof for any claimed data values beyond these statements.
* Link stages with `Contract.compose` only after proving the first stage establishes the next domain. Use `Implements.transfer` when you have equality on every input. For output agreement, also establish determinism of the reference result.
* Use terminating definitions and check the final theorems with `#print axioms`. Report exact theorem names, imports, compilation commands and dependencies. Avoid placeholders, new axioms, unsafe definitions, partial recursion and native evaluation as proof. The supplied audit targets this library and examples. Audit your own theorems separately.
* Prove conversions between mathematical and machine integers, including overflow, shift widths, truncation and signed division. Check that abstract array indices describe the actual storage. For floating point, account for operation order, rounding, fused operations and compiler flags. Document foreign functions and any external FFI boundary.

## Non-Lean implementations

Use the same premises and conclusions as **design and test guidance**. You can do this without installing Lean. Write down the preconditions before choosing data types. Check externally controlled lengths before arithmetic, express internal invariants as assertions, and compare against an independently computed result. When possible generate valid states, then change one premise at a time. A violated mathematical premise can make a theorem inapplicable without necessarily requiring format rejection. Consult the spec for the required response.

| Local property | Boundary test and expected result |
| --- | --- |
| Cursor movement | Capacity 16, position 9, width 7 ends at 16. Width 8 exceeds capacity. Test position beyond capacity before subtracting. |
| Truncated code | Use `k = floor(log2(n))` and the specified `get_bits(1)` extension for arithmetic input. For alphabet 5 and two initial bits the cutoff is 3. Prefixes 0, 1, 2 consume no extra bit. Prefix 3 with a trailing 0 or 1 gives 3 or 4. Check the next cursor too. |
| Non-adaptive `get_bit()` | For length 16,777,217 and value 16,777,216, halving and subtracting leaves both at 8,388,608. Renormalization adds the next byte only to the value after shifting, so the strict bound still fails. With value 16,777,215 the strict bound holds. |
| Direct range division | Length 16,777,217 and value 16,777,216 pass the normalized-state bounds. With width 1 the divisor is 8,388,608 and quotient 2 fails the direct-code guard. Exercise this independently of a binary-model reader. |
| Stripe ownership | With offsets [0, 2, 2, 5], the middle span is empty and byte 2 belongs to the last span. This is a layout test. Check any stricter format rules separately. |
| RUN | For Full Zstd the six-bit field encodes length minus one. At zero-based column 9 of 12, length 3 fills the row and length 4 crosses it. Reject a RUN at the first stripe block. In a sufficiently wide row test 1, 64 and a synthetic invalid length 65 at the guard (no mode byte encodes it). At column zero of a later row copy from above, elsewhere from the left. Check copied trial indices, weights and mode/side cursors. |
| Predictor storage | Fill the history, wrap once and check that live coordinates remain distinct. Reject unavailable predecessor references according to the spec. A non-aliasing proof alone cannot validate a stored predictor. |
| Packing | Enumerate 243 trit tuples and 125 quint tuples, then every legal shorter length. Check decoded digits. A redundant code may canonicalize to different bits. Test padding and minimality separately. |
| Signed arithmetic | Averaging −3 and 5 then clamping gives 1. Clamping the first operand prematurely gives 2. Include a case with a negative intermediate in the actual endpoint path. |

The range-coding spec excludes the odd leftover position on valid input. For non-conformant input either reject `value >= 2*(length >> 1)` before `get_bit()` and stop all later reads on sticky failure, or follow the specified unsigned 32-bit wrapping policy including the clamped symbol lookup. Only use `RangeDecoderSpec.inside` where it has been established. Test `get_bit()`, `get_bits(1)` and adaptive `decode_bit()` separately. Never substitute one for another.

Run these as property or unit tests in addition to the supplied vectors. Report them as **tested only** unless you also provide a checked connection to the real program. A proof in another system can qualify if the report identifies the program semantics, checked statement, assumptions and reproduction steps.
