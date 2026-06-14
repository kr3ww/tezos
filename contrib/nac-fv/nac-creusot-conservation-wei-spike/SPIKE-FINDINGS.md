# Creusot spike — H2: conservation at the real wei range (not a u64 ceiling)

**Date:** 2026-06-14
**Question:** NAC-ATOM-3 conservation is proved on a `Vec<u64>` ledger with
`u64::MAX` guards, but the real cross-runtime balance/credit is `U256` wei. Audit
H2 witness: 19 TEZ = 1.9×10^19 wei > u64::MAX (1.84×10^19) — not representable in
the model's u64 slot, so the theorem was proved *out of domain* for real wei.

**Verdict:** `Proved (4 files) ✔`.

## What is proved (over u128, equation over Int — exact, no ceiling)
- `transfer(from, to, amt)` — value move; `result.0@ + result.1@ == from@ + to@`.
- `burn(from, amt, burned)` — net-burn; `balance + burned` invariant.
- `witness_above_u64_max` — a 1.9×10^19 wei balance (> u64::MAX) transfers
  conservatively: exactly the state the u64 model could not hold.
- `two_leg` — multi-leg (a→b→c), `a+b+c` invariant at wei range.

## Fidelity & scope (Tier B)
`u128` holds the entire reachable wei supply (≈1.1×10^27 wei = 1.1×10^9 tez ×
10^18) with a >3×10^11 margin below u128::MAX (≈3.4×10^38) — so **no real ledger
state is out of domain** (closing the u64 hole). The conservation *equation* is
stated over `Int` (the `@` values) so the claim itself has no ceiling. Residual
to Tier A: the literal `U256` type (via creusot extern_spec) and the general
∀-account fold (the atom-spike's u64 multi-leg, to be lifted to u128/Int).
