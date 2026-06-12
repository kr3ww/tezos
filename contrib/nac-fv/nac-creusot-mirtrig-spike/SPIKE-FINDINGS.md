# nac-creusot-mirtrig-spike — findings

**Status: Proved (7 files) ✔ — no admits, no `#[trusted]`. A13's
plumbing half machine-checked: the MIR-failure-to-revert-pair trigger
of `cross_runtime_transfer` is SOUND — `theorem_a13_trigger`: the
revert pair runs IFF some operation in the group fails, and the receipt
list on the revert path has exactly the RFC Example 4 shape
(`BackTracked* · Failed · Skipped*`).**

The subtlety the recopy surfaced (`tezos_execution/src/lib.rs`,
master): `transfer()` returns `Ok` even when internal operations
FAILWITH — failures live ONLY in receipts (comment `:1067-1071`). The
trigger is the last-receipt inspection
(`internal_receipts.last().is_none_or(is_applied)`, `:1072-1074`),
sound ONLY because of the `failed` LATCH in
`execute_internal_operations` (`:388-446`): once an operation fails,
every later one is pushed `Skipped` WITHOUT executing — so no `Applied`
receipt can ever follow a failure. This is invariant-grade: captured as
**I-16** in the spec.

## PT — fidelity ledger

1. Op kinds collapsed to a success/fail boolean — every kind
   (Transfer/Origination/Event/Delegation) follows the same
   latch/Skipped/Failed pattern in the loop; the model is the
   control-flow skeleton.
2. The recursive sub-trigger (`:469-472`: each internal transfer
   inspects ITS sub-receipts' last element, same pattern) is flattened
   to one level; the flat-list DFS interleaving and the
   `drain_reentrant_crac_ops` watermarks (L2-1300) are out of scope —
   NAC-EVT territory.
3. `BlockAbort` errors propagate out of the loop (no latch) — 5xx
   class, out of scope (NAC-CLASS).
4. What REMAINS of A13: (a) recopy faithfulness of this control flow;
   (b) the interpreter half — "a MIR `FAILWITH` inside `transfer()`
   surfaces as the failure signal (an `Err` or a non-Applied receipt)"
   — same class as PM1's op-semantics residue.

## Notes

- The `ff` (first-failure index) logic function + its bounds lemma
  carry every invariant; the loop's latch ⟷ `ff(ops, i) < i`
  correspondence is definitional per branch.
- Hit the no-derives trap AGAIN (`#[derive(PartialEq)]` →
  DeepModel/ambiguity) — the rule stands: never derive in spike models.
