# nac-creusot-atom-spike — findings

**Status: Proved (57 files) ✔ — no admits, no `#[trusted]`. M3 probe complete (all four ATOM theorems, lite) + S2-full DONE (`theorem_atom1_twin_catch_restores`, both call disciplines) + ATOM-5/6/7/8 — ATOM-1's independence clause (c) FULLY discharged at the model level: outcome, durable state, receipt counts and receipt seq-values-up-to-offset are pure functions of (program, fuel), on a verbatim-transplanted, statement-faithful model recopy of `michelson_journal.rs` (current master), under A1 + A14 + PJ1-PJ11.**

Audited 2026-06-12 (twin-chain fidelity audit): transplant byte-identical;
recopy statement-faithful vs current master (drift zero since snapshot);
no semantic divergence on any reachable input. Honest scope: receipts
collapsed to a status enum (PJ3), paths to indices (PJ1/2), host = the A1
reference (replace-semantics of store_move and indexed_path injectivity
are A1 fine print); error paths out of scope (PJ6); dispatch slots and
alias-origination internals outside the restored state (PJ11).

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

## S2 increment 1 — conservation + failed immunity (2026-06-11, later)

New op `FailMich(tag)` records a FAILED receipt then fails — making the
`failed`-immunity clause non-trivial. `serve` now ensures: failed is
append-only (prefix-preserved), and **receipt conservation** —
`|pending| + |backtracked|` never shrinks (migration moves, emission adds,
nothing deletes). `theorem_atom1_catch_restores` gains the clauses: the
failed subtree's FAILED receipts **survive the revert** (immune), and
nothing vanished across the catch (arithmetic conservation). Remaining for
S2-full: the M2 twin-type import and the multiset exactness of migrated
tags; the (c) independence two-run lemma stays M3b.

## S2 increment 2 — exact accounting (2026-06-11, later)

`MichReceipts.emitted`: an append-only emission log (ghost audit trail) —
every `EmitMich` lands in pending AND emitted; migration never touches it.
The conservation law becomes **exact and invariant**:
`|pending| + |backtracked| − |emitted|` is constant under every operation.
The catch theorem's clause is now an equality: backtracked grows by
EXACTLY the subtree's emissions — nothing vanished, nothing duplicated.
Solver note: long conjunction in one `#[ensures(match …)]` hit the macro
recursion limit — `#![recursion_limit = "512"]` at crate root fixes it.

## ATOM-2-lite + ATOM-4-lite (2026-06-11, later)

`theorem_atom2_failwith_erases_group`: the no-catch (group semantics)
variant — a failing group is erased exactly, INCLUDING through inner
`CracToEvm` crossings that already committed (EJ-3's force), with the
exact receipt accounting. The MIR trigger half stays assumption A13.

`theorem_atom4_no_user_abort` + `kernel_fault`: `Outcome::Aborted` exists
and is inhabited (kernel-internal), but `serve` over the user alphabet
**cannot return it** — every user-expressible failure is the catchable
`Reverted`. Architecture statement only; adds NO production coverage
(I-12 untouched). The crossing matches carry vacuous Aborted arms
(`proof_assert!(false)` under the callee contract).

## ATOM-3-lite — supply conservation (2026-06-11, later)

`theorem_atom3_supply_conserved`: across transfers, crossings, catches and
reverts, `Σ ledger` is **exactly conserved** — no user-alphabet path mints
or destroys value. Machinery: a third journal (the ledger, reusing the
proven EJ model) checkpointed in lockstep — faithful to prod's accounts
subtree under the A7 snapshot root (the NAC-BURN read); `ledger_transfer`
guarded (underfunded/overflow ⇒ catchable, zero mutation); `sum` +
`lemma_sum_set` (Σ under an index write — recursive, ext_eq tail
decomposition). PM-A3: single-unit ledger — the cross-precision dust leg
is the separately-proven NAC-VAL-3 floor; fees/refunds out of scope (PM6).
Solver note: `@` only parses inside `pearlite! {}` in #[logic] bodies.

## ATOM-3 multi-leg lift (2026-06-12, later — PM6 closed at ledger level)

`theorem_atom3_multi_leg` (Proved, 55 ✔): over ANY sequence of plain
transfers, fee-carrying transfers and dust burns,
`Σ balances(final) + total_burned == Σ balances(initial)`. Fees are
REDISTRIBUTION (`ledger_transfer_with_fee`: from pays amt+fee, to gets
amt, collector gets fee — Σ conserved exactly); dust is DEBITED, never
minted (`ledger_burn` returns the burned amount; conservation is exact,
and `result ≤ amt` is part of the contract — the missing bound was the
one failing subgoal: the accumulator overflow check needs it).
Cross-precision legs still compose via the proven NAC-VAL-3 floor
(PM-A3 unchanged).

`theorem_atom3_crossing_wired` (2026-06-12, later; 56 ✔ first-shot):
the CHECKPOINT-PROTOCOL wiring — value crossings (caller debited `amt`,
callee credited `amt − dust` as credit-then-burn) inside ledger frames:
dust is realized ONLY when the crossing commits; a reverted crossing
restores the debit wholesale and burns nothing.
`Σ final + burned == Σ initial` over any crossing sequence, and the
checkpoint stack is restored exactly. Remaining for ATOM-3: the value/
dust legs inside the RECURSIVE dispatch loop (`serve`'s crossing arms
carry no value today) — nesting-grade integration.

## ATOM-3 recursive wiring (2026-06-13 — the dust enters serve)

`Prog::CracValToMich` + the generalized conservation clauses on `serve`
(Proved, 57 ✔, all existing theorems re-proved): value-carrying
crossings inside the RECURSIVE dispatch loop —
`Σ ledger + burned` is invariant and `burned` is monotone, for any
program, nesting included.

**Design bug caught BY the conservation clause** (worth its own
invariant, I-17 in the spec): the first draft kept `burned` as a plain
monotone counter — but an OUTER revert restores the ledger wholesale,
including the debits of INNER committed crossings, while their dust
stayed counted → conservation provably broken. The fix mirrors prod's
semantics: in prod the dust is IMPLICIT in the balances (no counter),
so an outer revert un-realizes it automatically; an explicit dust
counter must therefore be REVERT-SCOPED like the rest of the state
(`b0 = w.burned` at frame open, restored at every revert site — all
three crossing arms). Forward-looking: any dust/burn accounting ever
added to the kernel must be journal-scoped or it silently breaks
conservation.

Fidelity note (PM-A3 extended): the model's fee leg is REDISTRIBUTION
(`theorem_atom3_multi_leg`); prod's operation fees are
receipt-metadata + burn (NAC-BURN read) — which durable legs prod's
fee flow actually has on master is the remaining review item.

## PM-S2F — protocol-fidelity ledger (audit 2026-06-12)

The journal MACHINERY is verbatim (audited); the CALL PROTOCOL in
`serve_t` is a caller-side specialization of prod's discipline:
1. **Open-to-snapshot window (the residual assumption):** prod separates
   the frame open (revm `JournalTr::checkpoint`, `revm/src/journal.rs:321`,
   on EVERY EVM frame) from the A7 snapshot (callee-side,
   `tezos_execution/src/lib.rs:1045-1048`, `tezosx-tezos-runtime/src/
   lib.rs:1060-1067`); serve_t fuses them adjacently. A durable Michelson
   write in prod's window would NOT be restored (`michelson_journal.rs:
   433-434` early return). None exists on current master (verified) — but
   this is a code-discipline invariant the theorem ASSUMES by
   construction, not verifies. **Named A14 in the spec § 7 (2026-06-12,
   later)**, with the candidate lint recorded there.
2. **Callee layer not composed — CLOSED 2026-06-12 (later):** the new
   `ProgT::CracProd` arm composes prod's two-layer discipline — callee
   `checkpoint(host, root)` paired with `checkpoint_commit`/
   `checkpoint_revert`, then the frame close, where `revert_frame` takes
   its **early-return path** (prod's common failure shape). Proved within
   `serve_t`'s full contract (37 ✔, first-shot): both call disciplines now
   coexist in the same loop and theorem envelope.
3. **Seq-exhaustion polarity DIVERGENT:** model = catchable revert;
   prod = panic/abort (`checked_add().expect()`, :205-212). Unreachable
   (2^64/block, A4); comment fixed.
4. **Multiplicity:** prod frames carry 0, 1 or 2+ snapshots (plain EVM
   frames; gateway frame with ensure_alias + CRT); serve_t fixes exactly 1.
   The 2+ case is sound only under A7 same-root — covered by the twin's
   total contracts, not by the composition theorem.
5. Conservation ("nothing deletes") is a within-frame-protocol invariant;
   prod has out-of-protocol consumers (`drain_reentrant_crac_ops`).

## ATOM-5 — outcome independence, (c) step 1 (2026-06-12, later)

`theorem_atom5_outcome_independent` (Proved, first-shot, 40 ✔): on the
emission-free fragment, `serve_t`'s OUTCOME is a pure function of
(program, fuel) — control flow never reads journal or store state. Two
arbitrary worlds (one right after a caught CRAC failure, one where the
crossing never ran) drive the same program to the same outcome.

Shape: a `#[logic]` `pure_outcome(p, fuel)` mirroring `serve_t`'s
branching, a determinism ensures on `serve_t` itself
(`emit_free(p, fuel@) ==> result == pure_outcome(p, fuel@)`), and the
two-run wrapper theorem. EmitMich is excluded (`emit_free`): its
`u64::MAX` guard reads `next_receipt_seq` — the one state-dependent
branch (unreachable in practice, A4).

Solver lessons:
- ADTs have NO structural `WellFounded` in Creusot — `#[variant(p)]` on a
  `Box` cons-tree is rejected. Fuel-index the recursive logic predicate
  instead, mirroring the loop's fuel consumption EXACTLY (body and
  continuation each get fuel-1), so the induction hypotheses line up.
- A determinism clause on the loop itself is the only place it can live:
  a wrapper cannot derive result-equality from a frame-discipline
  contract; the clause discharges by IH at every return point when the
  pure function mirrors the branching one-to-one.

Remaining for (c): state-effect independence (final stores + pending
receipts equal up to receipt-seq offsets — `next_receipt_seq` is monotone
across reverts by design, so seq tags DO differ after a caught failure;
the lockstep two-run lemma is M3b).

## ATOM-6 — state-effect independence, (c) step 2 durable half (2026-06-12, later)

`theorem_atom6_state_independent` (Proved, first-shot, 42 ✔): on the
emission-free fragment, two worlds whose root subtrees START with equal
views — e.g. one right after a caught CRAC failure (ATOM-1: restored
byte-for-byte) and one where the crossing never ran — END with equal
views and equal outcomes after the same program. With ATOM-5 this
discharges the DURABLE-STORE half of ATOM-1's independence clause
("the caller's subsequent effects MUST be independent of f").

Shape — same lever as ATOM-5, no lockstep product function needed:
- `byte_vec` ensures strengthened to pin the written value
  (`result@[0]@ == x@ % 256`; body masks before the cast so the
  truncation is lossless).
- `pure_write(p, fuel) -> Option<Int>`: the durable effect as a pure
  function of the program — `None` = view left as found, `Some(n)` =
  one-byte payload `n`. Composition: commit keeps the body's writes
  (`k`'s effect over the body's), caught revert discards them.
- `view_matches` ensures on `serve_t` (`emit_free ==> view_matches(
  pure_write(p, fuel), entry_view, final_view)`), discharged with ZERO
  additional arm asserts — the existing hop batteries (snapshot capture
  content, prefix preservation, revert restoration) already carry it.
- The two-run theorem then needs only the Seq extensionality bridge
  (`ext_eq` on the two final views in the `Some`/`Some` case).

The remaining (c) residue is now exactly the RECEIPT half: pending
receipts pushed after the caught failure carry seq tags offset by the
failed frame's consumption (`next_receipt_seq` monotone across reverts,
by design — receipt-uniqueness). Statement for M3b: equal pending
SUFFIXES up to a constant seq offset. Audit-trail fields (backtracked,
failed) intentionally differ — they record the failure.

Solver lesson: `@` in `#[logic]` bodies parses only inside
`pearlite!{}` (hit again — third time; the lift: ALWAYS wrap logic fn
bodies in `pearlite!{}` from the start).

## ATOM-7 — receipt-count independence, (c) step 3 (2026-06-12, later)

`theorem_atom7_receipt_count_independent` (Proved, first-shot, 46 ✔):
under seq HEADROOM (`next_receipt_seq + pure_emits(p, fuel) ≤ u64::MAX`,
per world — guaranteed in practice by A4), the receipt dimension is
state-independent for ALL programs, emissions included: two arbitrary
worlds running the same program consume the same number of seqs and grow
`pending` by the same count.

Shape — the functional lever generalized past the emission guard:
- `pure_emits(p, fuel)`: seqs consumed, as if the guard never fires. A
  REVERTED body still counts (`next_receipt_seq` is monotone across
  reverts by design — receipt uniqueness); only `pending` is truncated.
- `pure_pending(p, fuel)`: surviving pending growth (Crac-Reverted drops
  the body's contribution — `revert_frame` truncates to the checkpoint
  count).
- Three HEADROOM-GUARDED ensures on `serve_t` (implication, NOT a
  requires — existing theorems untouched): outcome == pure_outcome,
  next_seq evolution, pending-length evolution. Headroom propagates
  through the arms by `lemma_emits_nonneg` hops; in the EmitMich arm the
  guard branch is refuted under headroom (next == MAX would force
  pure_emits(k) ≤ −1).

The (c) independence clause is now discharged on THREE dimensions:
outcome (ATOM-5), durable store (ATOM-6), receipt counts (ATOM-7). The
sole residue: the seq VALUES on new pending receipts differ between the
two runs by each world's starting `next_receipt_seq` (a constant
offset) — the content/offset statement needs a `Seq<Int>`-valued offsets
spec with base threading (M3b final step). Audit-trail fields
(backtracked/failed) intentionally differ — they record the failure.

## ATOM-8 — receipt-content independence up to offset, (c) closed (2026-06-12, later)

`theorem_atom8_receipt_offset_independent` (Proved, 52 ✔): under seq
headroom, the i-th NEW pending receipt of two runs of the same program
carries the same seq RELATIVE to each world's starting
`next_receipt_seq` — `seq − start` is a pure function of
(program, fuel, i). Exact machine-checked form of "pending suffixes
equal up to a constant per-world offset". With ATOM-5/6/7 this CLOSES
ATOM-1's independence clause (c) at the model level: after a caught CRAC
failure, the caller's subsequent durable effects and receipts differ
from the never-ran world only by the failed frame's seq consumption.

Spec shape: `aoff(p, fuel, start) -> Seq<Int>` — ABSOLUTE seq values
(base threaded through the recursion by `pure_emits`), so `serve_t`'s
content ensures needs no shift lemma in its own induction; the shift
(`aoff(p,f,b)[i] == b + aoff(p,f,0)[i]`) only bridges the two runs in
the final theorem.

Solver lessons (a 5-iteration debugging session — each general):
- A logic lemma's contract is exported as axioms ONLY into modules that
  REFERENCE it: `lemma_singleton_ix` existed and proved, but the shift
  lemma's task had no singleton axioms until the lemma was CALLED in its
  body. Check the `-X` task dump for which axiom families are present.
- Deep case-splits on a recursive function's RESULT (`pure_outcome
  body`) do not happen spontaneously inside big contexts — materialize
  them: match on the function result in lemma BODIES; match-formed
  `proof_assert!` in program arms (the definitional unfolding per case
  becomes a hypothesis).
- A hop assert that is only true under an ensures' premise must CARRY
  THE GUARD (`HR ==> …`): unguarded hops are unconditionally false and
  undischargeable — the failure mode looks identical to a search
  timeout.
- Provide concat indexing in SUBTRACTION form too
  (`s[i] == b[i − a.len()]` for `i ≥ a.len()`): solvers do not
  synthesize the `i = a.len() + j` witness.
- `why3find prove -X` prints the failing TASK (goal + hypotheses) — the
  fastest diagnosis loop; the standalone run needs
  `~/.local/share/creusot/bin` in PATH or cvc4/cvc5 silently drop out
  and phantom failures appear (the cargo run is the ground truth).

## S2-full step 2 — twin-driven dispatch loop (2026-06-12)

`serve_t` + `theorem_atom1_twin_catch_restores` (Proved): the crossing
block drives the verbatim-recopied `michelson_journal.rs` machinery in
the canonical CRAC order (a specialization of prod's call discipline —
see PM-S2F above). The theorem: for ANY callee program,
journal/store state and fuel, a caught failing crossing restores the
world subtree byte-for-byte, the caller's pending receipts exactly, and
failed receipts are immune. Emission exhaustion is a catchable failure
(prod's checked_add semantics).

Solver lessons (hard-won):
- ensures clauses are 0-INDEXED in Why3 goal names ("ensures #7" = the
  8th attribute); `why3find prove -s` + the session XML locates failing
  leaves exactly — stop guessing from proof.json positions.
- Never put in an ensures what the callees' contracts don't expose: the
  twin's `checkpoint` has no host.snaps length clause (it exists in
  `snap_copy` but contracts are opaque at call sites) — a gratuitous
  `snaps.len() >=` clause was undischargeable at every path through a
  checkpoint. Clause-bisection (drop a block, re-run) isolates this in
  two runs.
- A first-hit-latch bound like `next_seq + fuel <= MAX` is FALSE when an
  arm spends fuel twice (body + continuation); model exhaustion as a
  guarded catchable failure instead (prod's checked_add).
- The bundled why3find needs the creusot package symlinked into
  `_opam/lib/why3find/packages` to run outside cargo.

## S2-full step 1 — twin transplant (2026-06-11, later)

`src/twin.rs`: the journal spike's model portion (ModelHost two-region
store, MichelsonJournalModel, INV-J, push_external_checkpoint,
checkpoint/checkpoint_commit/checkpoint_revert, commit_frame,
revert_frame, receipt machinery) transplanted **verbatim** (lines 1-920,
crate attrs stripped) and re-proving in this crate — 17 more proof files.
Step 2 (next): drive the crossing block's Michelson half with the twin
(push_external_checkpoint / commit_frame / revert_frame) instead of the
EJ mirror, threading inv_j + linked through `serve`.

Solver lesson: a transplanted module gets fresh Coma hashes; a stale
partial session (recorded ✘) can block re-search — purge the function's
verif proof.json and re-run (with adequate `time` in why3find.json; the
hard revert_frame subgoals need ~10-30s).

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
