# nac-creusot-atom-spike — findings

**Status: Proved (10 files) ✔ — no admits, no `#[trusted]`. M3 steps S1 + S0 + S0b + ATOM-1(a)+(b)-lite done.**

The IFACE-EJ **reference implementation** (M3 design, spec § 6 Log
2026-06-11): a LIFO snapshot stack over a toy EVM state, with machine-checked
EJ-1 (checkpoint captures the view, mutates nothing), EJ-2 (revert restores
the captured view exactly; LIFO token discipline; older tokens live and
untouched), EJ-3 (commit keeps the view; every older token's captured view
survives). Plus the two composition theorems the ATOM lift uses:
`theorem_ej_revert_restores` and `theorem_ej_commit_composes` — an inner
COMMIT does not destroy the outer revert capability (the ATOM-2-critical
case). A8* therefore now has its reference-impl half: what remains assumed
is only "prod's JournaledState + tezosx checkpoint_revert glue behave like
this model" (review-grounded `revm/src/journal.rs:319/335`).

## S0 + ATOM-1(a)-lite (2026-06-11, later)

The dispatch loop `serve` is proven: frame discipline as ensures (every
pre-existing checkpoint of both journals live and untouched, depths
restored — I-6 by construction), and **`theorem_atom1_catch_restores`**:
for ANY callee program and any fuel, a caught failing crossing restores
both runtimes' views exactly. GO at the go/no-go gate.

## S0b — receipts (2026-06-11, later)

`MichReceipts` (pending/backtracked/failed) + `migrate_pending` mirror the
M2 twin's NAC-J3 receipt clauses (`pending' = pending[..rc]`,
`backtracked' = backtracked ++ pending[rc..]` IN ORDER, `failed' = failed`).
Every crossing block marks pending at entry and migrates on revert.
`theorem_atom1_catch_restores` now also proves the **(b) clauses**: on a
caught failing crossing, the caller's pending receipts are restored
exactly, the failed subtree's receipts are migrated (never vanished),
failed is immune. PM-S0b: receipts mirror the twin's *clauses* rather than
importing the twin's types (full import = S2-full, with the multiset-
exactness of the migrated tags).

Ledger PM-S0 (Creusot-shaped deltas): programs are Box cons-trees (no
recursion under Vec); ONE self-recursive `serve` (no mutual recursion in
Creusot) with the runtime side encoded in the op alphabet, not in types;
fuel debited at every step (a gas-like budget subsuming the depth cap);
BOTH sides on the EJ reference model. Next: S0b (swap the Michelson side
for the M2 journal twin — receipts, watermarks), S2-full (receipts +
independence clause).

## Notes
- Loop invariants CANNOT reference `(*x)` for the function's pre-state
  (it reads the CURRENT borrow there) — snapshot the original at entry
  (`let orig = snapshot!(…)`) and state invariants against the snapshot.
- `Seq` extensional equality at the end of a copy loop: `out@.ext_eq(v@)`.
