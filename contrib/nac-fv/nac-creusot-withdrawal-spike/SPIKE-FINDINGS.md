# nac-creusot-withdrawal-spike — findings

**Status: Proved (17 files) ✔ — no admits, no `#[trusted]`.**

NAC-J6: no L1 withdrawal / outbox effect queued **inside a reverted CRAC
frame** ever reaches L1. This is the L1-theft-class property — a
reverted-frame withdrawal that still fires is strictly worse than any
intra-L2 atomicity break.

## What is proven

- `Layered` models the EVM `LayeredState` withdrawal queue + its
  checkpoint stack (watermarks), with INV-W (watermarks non-decreasing,
  ≤ queue length).
- `checkpoint` / `push_withdrawal` / `checkpoint_commit` /
  `checkpoint_revert` / `finalize` fully characterized; **revert
  truncates the queue back to the frame's watermark**.
- **`theorem_j6_reverted_withdrawal_never_fires`**: a withdrawal queued
  inside a frame that reverts is **not** in the finalized queue (what
  reaches L1) — for any prior queue content.
- **`theorem_j6_commit_survives_revert_drops`**: a committed inner
  frame's withdrawal survives to finalize and a reverted inner frame's
  does not — the two are independent.

## Why this holds in prod (code research, 968266fcd8)

The model is faithful to a confirmed prod mechanism, not an idealization:
- withdrawals are queued in `LayeredState` (`layered_state.rs:141-143`)
  with a checkpoint entry log;
- `checkpoint_revert` replays the log in reverse, popping each withdrawal
  (`layered_state.rs:168-209`); `Journal::checkpoint_revert` drives it
  (`revm/src/journal.rs:335-337`);
- only on commit does `Journal::finalize` transfer survivors to the DB
  (`journal.rs:397-403`); the outbox is flushed at block promotion
  (`block.rs:421`) — **after** all transaction reverts are final.

So the withdrawal queue is **inside** the revert scope (the layered
in-memory state), not a side-region, and the flush is strictly after
finalization. NAC-J6 holds **by construction** in prod; this spike proves
the discipline ∀-quantified.

## NAC-ALIAS-G8 (alias materialization atomicity) — same mechanism

Grounded in **master `b88d8af30d`** (not the battle-test): the EVM alias
is staged in `layered_state.create_alias` and "reverts with its EVM frame
and flushes only at commit, so a failed parent leaves no durable state"
(`tezosx-ethereum-runtime/src/lib.rs:700-705`). So a materialized alias is
**one atomic staged item** in the same revert-scoped layer as withdrawals
— `theorem_g8_reverted_alias_leaves_no_state` (a failed parent cannot
brick or half-create a victim's alias: no code-without-classification
half-state is even representable) and `theorem_g8_committed_alias_persists`
(committed → durable) give the full all-or-nothing.

**NAC-BURN is per-runtime** (clarified 2026-06-10): storage cost follows
each runtime's own model. **EVM storage is metered in gas** (no separate
storage burn) — so an EVM alias's materialization cost is part of the EVM
frame's gas accounting, **revert-scoped by construction**: a reverted
frame is not charged, and there is no separate "burn" to leak. So on the
EVM alias path NAC-BURN is subsumed by NAC-ALIAS-G8 (the staged alias
reverts with the frame). The **Tezos-side** storage burn (µtez, its own
model) and whether it sits inside the CRAC revert scope on master is the
only open part — not yet verified against master `file:line`, so no
leak/Target claim. Marked pending (Tezos side only).

## Fidelity ledger (model → prod deltas)

| # | Delta | Risk |
|---|-------|------|
| PW1 | revert modeled as truncate-to-watermark; prod replays an entry log in reverse (pop loop) | identical final queue; pop order differs |
| PW2 | a withdrawal is an opaque `u64` id; prod is an `OutboxMessage` with payload | the property is about *presence in the queue*, not payload |
| PW3 | one queue + watermark stack; prod splits layered-state entry kinds (tickets, deposits, withdrawals) | the withdrawal kind is the L1-effect one; others share the same checkpoint discipline (the research confirms tickets/deposits use the same entry log) |
| PW4 | finalize returns the queue; the prod DB-commit + `flush_queue` at block promotion is modeled as "the survivors" | the flush-after-finalize ordering is the load-bearing fact (research), assumed here |

## Notes

- Same shrink-loop pattern as the journal spike: a `len ≤ old_len`
  invariant is needed or the `subsequence` length axiom never fires.
- This is a *separate* spike rather than an extension of
  `nac-creusot-journal-spike` to avoid re-touching every frame contract
  there; the two share the watermark-stack discipline.

## 2026-06-11 — fidelity-audit ledger addition

PW5: the spike requires `checkpoints.len() > 0` where prod uses
`depths.pop().unwrap_or(0)` — the same silent-fallback family the journal
spike modeled TOTALLY (H-0189 wipe). Inconsistent treatment, now
documented; modeling it totally is queued. Master also added a
`CreateAlias` entry + revert arm (consistent with the G8 section).
