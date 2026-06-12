# nac-creusot-evmj-spike — findings

**Status: Proved (11 files) ✔ — no admits, no `#[trusted]`. A8\*'s EVM
half machine-checked on a statement-faithful recopy of revm's ACTUAL
replay-undo mechanism (revm-context 15.0.0, the version pinned by the
kernel's Cargo.lock): `theorem_a8_ej2_frame_revert` — a failing frame,
closed by `checkpoint_revert`'s reverse drain, restores the WHOLE state
exactly and leaves the journal at its entry length, for ANY body
program, any state, any fuel.**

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

## PEJ — protocol-fidelity ledger

1. **Entry alphabet collapsed to the had-value shape** (`Entry { slot,
   had }`) — covers prod's StorageChanged / BalanceChange / NonceChange
   revert arms (`entry.rs:355-411`: all restore a recorded previous
   value). NOT yet modeled: `BalanceTransfer`'s INVERSE-ARITHMETIC undo
   (`from += balance; to -= balance`, `entry.rs:362-368`) whose prod
   comment "we don't need to check overflow and underflow" relies
   exactly on the reverse replay order — a worthwhile next increment
   (the model would prove the no-overflow fact the comment asserts).
   Flag-only entries (AccountWarmed/Touched/Created, NonceBump's
   saturating bump) out of scope: metadata, not value state.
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
