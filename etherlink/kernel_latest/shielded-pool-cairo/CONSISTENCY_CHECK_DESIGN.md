# Consistency Check — In-Circuit Soundness Gate

For the Herodotus fork (per HERODOTUS_FORK_SPEC.md). Companion design doc for milestone M2.

## Why it matters

Lifting `QueriesBranching` to `frontend.Variable` introduces a soundness gap: a malicious prover could submit a proof with `claimedBranchCode[L][q]` that does **not** match what the FS-derived positions actually imply. The verifier circuit must prove this can't happen.

## The check (per layer L, per query q)

Given:
- `pos[L][q]` — FS-derived position at layer L (from `unsorted_query_locations >> L`, deduplicated)
- `dedupedPositions[L+1]` — the deduped set of positions at layer L+1
- `claimedBranchCode[L][q]` — the witness-provided branch code

Compute:
```
leftChildPos  = 2 * pos[L][q]
rightChildPos = 2 * pos[L][q] + 1
leftPresent   = (leftChildPos  ∈ dedupedPositions[L+1])  // bool
rightPresent  = (rightChildPos ∈ dedupedPositions[L+1])  // bool
expectedBranchCode = leftPresent | (rightPresent << 1)   // 0..3
```

Assert:
```
claimedBranchCode == expectedBranchCode
```

## Implementation strategy (gnark)

### Option A — Σ-of-IsEqual membership (chosen)

For each (L, q) pair:
```go
// Compute leftPresent and rightPresent via membership tests.
leftPresent  := frontend.Variable(0)
rightPresent := frontend.Variable(0)
for i := 0; i < maxDeduped[L+1]; i++ {
    leftPresent  = api.Add(leftPresent,  api.IsZero(api.Sub(leftChildPos,  dedupedPositions[L+1][i])))
    rightPresent = api.Add(rightPresent, api.IsZero(api.Sub(rightChildPos, dedupedPositions[L+1][i])))
}
// (Note: needs enable_bit gating for padded slots — only count "real" deduped positions.)

expectedBranchCode := api.Add(leftPresent, api.Mul(rightPresent, frontend.Variable(2)))
bits := api.ToBinary(claimedBranchCode, 2)
api.AssertIsEqual(expectedBranchCode, claimedBranchCode)
```

### Option B — logderivlookup of (pos, present) pairs (rejected)

Less direct. Requires building a lookup table per layer with the "presence" bits, then doing 2 lookups per query. Total constraints similar, but indirection adds bookkeeping cost. Skipped.

## Constraint cost estimate

For each query at layer L:
- 2 membership tests (left, right)
- Each: |dedupedPositions[L+1]| × (Sub + IsEqual + Add) ≈ N × 2 R1CS
- ToBinary(branchCode, 2): 3 R1CS
- AssertIsEqual: 1 R1CS
- **Per query: ~(4N + 4) R1CS**

At production n_queries=23 with max envelope per layer ≈ 23 and ~49 layers (sum first-layer Merkle levels + inner-layer Merkles):
- Total constraints ≈ 49 × 23 × (4 × 23 + 4) ≈ **108K R1CS**

Vs 130M baseline: **+0.08%**. Negligible.

## Edge cases

### Padded slots in dedupedPositions
When `dedupedPositions[L+1]` is shorter than max envelope, padded slots hold sentinel values. The IsEqual against them must NOT trigger present=true accidentally.

**Solution:** sentinel = `1 << 32` (well outside the valid position range, see `fri/fri.go:304` for existing pattern). Real positions are `< 2^log_evaluation_domain_size ≤ 2^26`. Sentinel `2^32` can never collide with a real query position.

### Last layer (no children)
At layer L = maxLogSize (the leaf level), there are no children. The branchCode field is effectively unused. Skip the consistency check at this layer.

### Layer below dedupedPositions array end
If `claimedBranchCode` array has entries for layers beyond the FRI structure (padded slots in the array itself), the enable_bit gating from M1.1 handles this. No additional logic needed in M2.

## Soundness argument sketch

The check ensures:
1. **No fake branchings:** prover cannot claim leftPresent=1 if leftChildPos is not actually in dedupedPositions[L+1] (the Σ-of-IsEqual would yield 0).
2. **No omitted branchings:** prover cannot claim leftPresent=0 if leftChildPos IS in the set (would yield 1, breaking AssertIsEqual).
3. **Consistency across queries:** all (L, q) pairs use the same dedupedPositions[L+1] set (the lookup table is built once per layer), so prover can't claim different membership for different queries.

Combined with the existing FRI verification soundness, this closes the new attack surface introduced by lifting the branchings.

## Test plan (M2)

1. **Positive tests:** Run the check with real proofs of various Cairo programs. All claimed branchCodes match computed expectedBranchCodes. AssertIsEqual passes.
2. **Negative tests:** Inject malicious branchCodes (off by 1). Circuit refuses (AssertIsEqual fails at Prove time).
3. **Padded slot test:** Verify sentinel values in deduped padding correctly produce present=0 for all queries.
4. **Constraint count measurement:** confirm ≤ 200K extra constraints at maxEnv=23 (target 108K, tolerance 2x).

## Open questions

1. **Cost of api.IsZero:** in gnark v0.14, IsZero is typically 2-3 R1CS (one constraint for the zero-check, one for the boolean range). Refine estimate if higher.
2. **Should we use a hint for the membership lookup?** Hints introduce non-determinism; for soundness-critical checks we prefer pure arithmetic. Decision: stay with Σ-of-IsEqual unless gnark v0.14 has an attested-secure membership primitive.
3. **Reuse with FRI fold?** The check structure can be reused for the `fri.go` FRI fold branching too. Likely some shared helper. M2 includes refactoring.

## Estimated effort (M2)

- Design + soundness review: 2-3 days
- Implementation: 3-4 days
- Tests + measurement: 2-3 days
- **Total: ~2 weeks (1 senior gnark eng)**
