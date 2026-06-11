# nac-creusot-evt-spike — findings

**Status: Proved (7 files) ✔ — no admits, no `#[trusted]`.**

NAC-EVT merge uniqueness (session target 3): `theorem_evt_merge_unique` —
if the target receipt carries ≤ 1 synthetic CRAC-ID event, the merged
receipt carries **exactly one** iff either side carried one (never two,
never zero), and every non-synthetic internal op (transfers, originations,
user EMITs) of both sides passes through.

## Model & fidelity ledger

Recopy of `merge_crac_internals` (`kernel/src/apply.rs:477-537`, master
`0766a884b0`) over `Iop ::= Synth | Other(u64)`.

| # | Delta | Risk |
|---|-------|------|
| PE1 | iterator `partition` / `extend` / `mem::take` rewritten as index loops building a fresh vector | same final sequence; order preserved |
| PE2 | receipts flattened to one internal-op list (prod: batch.operations → Transfer.internal_operation_results) | the merge only ever touches that list (first op asserted Transfer in prod) |
| PE3 | `is_synthetic_crac_event` modeled as a variant test | prod reads the event tag; classification-by-variant is I-9's pattern |

What stays review-grounded (NOT proved here): the per-receipt discipline
(each side carries ≤ 1 event — `build_crac_receipt` guarantees, the
`requires`), and the before-effects ordering clause (`apply.rs:283-299`).

## Notes
- `count == len` does NOT give SMT `is_synth(s[0])` — induction; fixed
  with a pointwise `forall` loop invariant instead of count arithmetic.
- `count_synth` needs an explicit non-negativity lemma (`lemma_count_nonneg`).
- Known traps re-hit: no derives (DeepModel/ambiguity), `len() > 0` not
  `is_empty()`, don't reference a moved value in `proof_assert!` (use the
  seq element).

## 2026-06-11 — fidelity-audit ledger addition

PE2 sharpened: two release-mode prod paths fall OUTSIDE the model:
(i) if target's first op is not a Transfer (or batch empty), prod silently
performs NO merge (debug_assert only); (ii) internals of non-Transfer
receipts in `other` are dropped by the flat_map, not merged. The theorem
covers the Transfer/Transfer path build_crac_receipt guarantees.
