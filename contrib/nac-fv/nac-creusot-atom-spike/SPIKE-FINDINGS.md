# nac-creusot-atom-spike — findings

**Status: Proved (7 files) ✔ — no admits, no `#[trusted]`. M3 step S1 done.**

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

Next steps: S0 (World + op alphabets + serve recursion, inv_w preservation),
then S2 (`theorem_atom1_catch_restores` via frame_capital).

## Notes
- Loop invariants CANNOT reference `(*x)` for the function's pre-state
  (it reads the CURRENT borrow there) — snapshot the original at entry
  (`let orig = snapshot!(…)`) and state invariants against the snapshot.
- `Seq` extensional equality at the end of a copy loop: `out@.ext_eq(v@)`.
