# nac-creusot-evmj-spike — findings

**Status: Proved (21 files) ✔ — no admits, no `#[trusted]`. A8\*'s EVM
half machine-checked on a statement-faithful recopy of revm's ACTUAL
replay-undo mechanism (revm-context 15.0.0, the version pinned by the
kernel's Cargo.lock), with BOTH undo shapes:
`theorem_a8_ej2_frame_revert` — a failing frame, closed by
`checkpoint_revert`'s reverse drain, restores the WHOLE state exactly
and leaves the journal at its entry length, for ANY body program
(writes AND transfers, nested committed/reverted frames), any state,
any fuel. The `BalanceTransfer` inverse-arithmetic undo carries a
machine-checked no-overflow invariant (`wf_i`): prod's "we don't need
to check overflow and underflow" comment (`entry.rs:362-368`) is now a
THEOREM — every undo step lands exactly on a historical state because
of the reverse replay order.**

v2 (2026-06-12, later): the spec lifted to `Seq<Int>` level (`ints`
view) because Pearlite has no Int → u64 construction; `undo_i` is a
total Int fold, `wf_i` the per-step bounds predicate, threaded as a
SECOND replay-capital clause through `serve_e` and required by
`checkpoint_revert` (prod's implicit claim made an explicit
precondition, provided by the frame protocol). First-shot green.

The mechanism is genuinely different from the snapshot reference model
(IFACE-EJ's reference impl in the atom spike): `checkpoint` records
INDICES only (`inner.rs:577-586`, no state copy); `checkpoint_commit`
decrements the depth ONLY — the committed frame's entries STAY in the
journal (`inner.rs:589-592`); `checkpoint_revert` drains the journal
suffix in REVERSE and undoes entry by entry (`inner.rs:595-614`). The
revert-through-committed-child property therefore holds STRUCTURALLY
(the parent's drain replays through the committed child's entries) —
in the snapshot model it needed the drain-rule invariant (I-2).

## Proof shape

- `undo_range(s, j, lo, hi)` — the denotation of
  `drain(..).rev().for_each(revert)` as a logic fold (last entry first).
- `checkpoint_revert`'s contract states the denotation exactly; its pop
  loop carries the invariant `undo_range(state, j0, c, len) == K`.
- `serve_e` (frame-structured dispatch loop) carries the **replay
  capital**: the journal suffix a run appends, reverse-replayed,
  restores the entry state — the journal-replay analog of the Michelson
  twin's frame capital (I-1). Compositional pieces:
  `lemma_undo_split` (fold composition — the algebra behind
  commit-keeps-entries), `lemma_undo_congr` (`undo_range` reads only its
  range — a child's argument survives the parent's later appends),
  `lemma_unwrite` (write-then-restore is the identity).

## PM1 shape lift — the iterative frame stack (2026-06-12, later)

`serve_iter` + `theorem_a8_iter_frame_revert` (Proved, 19 ✔): the SAME
restoration guarantee, carried by prod's EXECUTION SHAPE — an iterative
interpreter loop over an explicit frame stack (push on `Frame`, pop on
`Done`/`Fail`, fuel exhaustion unwinds every open frame by revert: the
OOG cascade). The proof's core is the **stack-indexed capital chain**:
a RECURSIVE predicate over the stack (each level's journal segment
reverse-replays its ghost entry state into the level below, every step
in bounds), with ghost `Snapshot<Seq<Int>>` anchors per level.

Design rules that made it work (now validated):
- chain recursive from the top — push/pop are one definitional unfold;
- guards propagate as `cur = Fail`, never early-return (an early `Rev`
  would skip the unwind and leave state unrestored);
- depth invariant `depth == d0 + stack.len()` + `depth + steps ≤ MAX`
  feeds `checkpoint`'s precondition.

Solver lessons (hard-won, 5 iterations):
- **The `proof_assert!(lemma(..); true)` hop pattern only works when
  every spec variable appears in the lemma's CONCLUSION** (goal-driven
  instantiation). A hypothesis-only parameter (the congruence `bound`)
  makes the spec axiom uninstantiable — the call leaves NO trace in the
  VC (and `let _ = snapshot!(lemma(..))` bindings are pruned as dead
  ghost code). Fix: eliminate hypothesis-only parameters from lemma
  signatures (express the bound from the structure, e.g. the stack's
  top checkpoint), and assert the lemma's content as a FULLY
  INSTANTIATED IMPLICATION (`chain(s, j1, ..) ==> chain(s, j2, ..)`)
  right after the call.
- Assert the EXACT invariant form as the last hop of every arm (in the
  freshest borrow's terms) — invariant re-establishment across borrow
  resolutions otherwise loses the facts.
- snoc/pop bridges: assert `stack == st_pre.subsequence(0, len-1)` +
  `prev_c/prev_e(st_pre) == <current-top expressions>` explicitly after
  every pop; the solver does not chain subsequence-get through `Level`
  structs alone.

## Flag entries + self-transfer adjudication (2026-06-12, later)

Entry alphabet COMPLETED (21 ✔, first compile-clean run): `Warm`
(AccountWarmed — undo = unconditional reset, `entry.rs:317-319`; the op
IS the cold→warm transition, prod journals only then) and `Bump`
(NonceBump — undo = SATURATING decrement, `entry.rs:375-378`; exact
under replay order because post ≥ 1). Four undo shapes now proven, on
BOTH dispatch shapes (recursive `serve_e` and iterative `serve_iter`).
The capital machinery needed zero changes — all lemmas are
`undo1`-generic.

Self-transfer (queue item 4) resolves as a DOC fact, not a model
change: prod **short-circuits** self-transfers (`transfer_loaded`,
`inner.rs:438-445` — balance check only, NO journal entry), so the
model's `from != to` requires is faithful; a `BalanceTransfer` entry
with `from == to` is unreachable in prod. (The model's `undo1` handles
`from == to` anyway — robustness, not fidelity.) Also confirmed: prod
DOES check overflow on the forward transfer (`checked_add`,
`inner.rs:465`); only the UNDO is unchecked — consistent with `wf_i`
being exactly the undo-side obligation.

## PEJ — protocol-fidelity ledger

1. **Entry alphabet: both VALUE shapes modeled** (`EntryK::Had` =
   StorageChanged / BalanceChange / NonceChange, `entry.rs:355-411`;
   `EntryK::Xfer` = BalanceTransfer's inverse arithmetic,
   `entry.rs:362-368`, with the no-overflow obligation `wf_i` proved).
   Fine print: the model's transfer op excludes self-transfer
   (`from != to` requires) — PROD-FAITHFUL: `transfer_loaded`
   short-circuits self-transfers without journaling
   (`inner.rs:438-445`); the undo algebra handles `from == to` anyway. Flag entries NOW IN SCOPE
   (Warm = AccountWarmed; Bump = NonceBump); still out: AccountTouched
   (its spurious-dragon PRECOMPILE3 skip is state-dependent),
   AccountCreated/Destroyed (multi-field flag bundles — same
   trivial-undo class). Balances at u64 scale vs
   prod's U256 (the headroom requires mirrors the supply bound; same
   P1-class delta as the amount spike).
2. **`drain(..).rev()` recopied as a pop loop** — same traversal order
   (last entry first), audited; `Vec::pop`'s creusot-std contract gives
   the popped-entry identity.
3. **`EvmState` (HashMap addr → Account { balance, nonce, storage })
   collapsed to one flat indexed region** (`Vec<u64>`). The undo
   algebra is per-slot and address-blind, so the collapse loses no
   revert structure; the account/storage two-level shape is PJ1-style
   fine print.
4. **Side queues out of scope**: `logs.truncate` /
   `selfdestructed_addresses.truncate` (revert-scoped side queues) —
   the layered-state analog (withdrawals) is proven in the withdrawal
   spike (NAC-J6).
5. **Exactly modeled**: depth saturating arithmetic. **Out of scope**:
   transient storage (`TransientStorageChange`), the spurious-dragon
   PRECOMPILE3 special case in AccountTouched's revert.
6. **The three-half glue** (`revm-etherlink/src/journal.rs:319-349`):
   prod's checkpoint/commit/revert each compose the michelson journal
   (atom-spike twin ✔), the layered state (withdrawal spike ✔) and
   `evm.inner` (THIS spike ✔). What remains review-grounded is only the
   composition order of the three calls — each half's discipline is now
   machine-checked.

## Solver lessons

- An index-assignment (`v[i] = x`) yields POINTWISE facts
  (`resolve_elswhere`), never the literal `set` term — a definitional
  fold like `undo_range` only matches the term. Bridge with
  `proof_assert!(v@.ext_eq(old.set(i@, x)))` right after the
  assignment.
- The popped-entry identity (`e == j0[len-1]`) must be asserted
  explicitly through the subsequence invariant before the undo step.
- First-run score: 14/15 — the serve loop, all three lemmas and the
  theorem proved first-shot; the whole debugging was the two hops
  above, both in `checkpoint_revert`'s loop.
- v2 (both undo shapes, `Seq<Int>` lift): first-shot green, 15 ✔ — the
  v1 hop pattern (ext bridge after every index assignment, popped-entry
  identity, capital split/congr at frame boundaries) transposed without
  surprises. Pearlite has NO Int → u64 construction (`x as u64` on
  `Int` is a non-primitive cast; no `of_int` in creusot-std): when a
  fold must COMPUTE machine values, lift the spec to `Seq<Int>` with a
  recursive `ints` view + a get lemma, and bridge every runtime
  mutation with `ext_eq` hops.
