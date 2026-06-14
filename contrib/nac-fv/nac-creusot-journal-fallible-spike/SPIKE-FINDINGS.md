# Creusot spike — H1: atomicity survives a FALLIBLE host

**Date:** 2026-06-14
**Question:** the existing journal proofs model the host store as **infallible**,
but the real `revert_frame` (`tezosx-journal/src/michelson_journal.rs`) returns
`Result<(), RuntimeError>` and propagates `host.store_delete(..)?` /
`host.store_move(..)?`. An independent Axis-2 audit (H1) found: if a `store_move`
fails **mid-revert**, the durable store is left **partially reverted**, the error
is **deferred** at the revm seam (`deferred_error.get_or_insert`, first-error-wins)
and execution **continues** — an arbitrary number of later frames run against the
corrupted state before the top-level abort. None of that is covered by the
infallible-host proof. Does atomicity actually survive a fallible host?

**Verdict:** `Proved (2 files) ✔` (Creusot → Why3 → Z3/CVC5/Alt-Ergo/CVC4).

## What is proved — faithful to the real fallible discipline

`host_set` models a **fallible** durable cell-write: it succeeds iff the host is
healthy and the index is in range (`result == (host_ok && i < w.len())`); on
failure it returns `false` and the working copy is left in an unspecified
(possibly partial) state — exactly the `?` early-return of the real
`store_delete`/`store_move`.

`run_block` runs a block over a working copy of the durable store with the
**real discipline**:
- **deferred-and-continue**: the first host failure flips `all_ok` and execution
  **does not stop** — later frames keep mutating the working copy;
- **promote-only-on-success**: at block end the working copy is promoted to the
  observable durable store **only if no failure occurred**; on any failure the
  block **aborts** and the durable store is left at its pre-block value (no
  promotion — faithful to the flush-at-promotion / 5xx-abort model, A15/NAC-J6).

**Theorem (`run_block`):**
```rust
#[ensures((forall<j> 0 <= j && j < frames@.len() ==> fok(frames@[j]))
          || result@ == pre@)]
```
i.e. **if ANY frame's host write failed, the post-block observable durable state
is exactly `pre`** — regardless of how the failed revert and every subsequent
frame corrupted the working copy. **Partial-revert state never escapes to the
committed store.** This directly answers audit hole H1.

## Fidelity & scope (Tier B — non-erasing recopy)

This is the **Tier B** approach (verbatim discipline, no erasure of the failure
mode), not Tier A (the real binary under Creusot — blocked by the Creusot ICE,
MIR-UNIFY). What it faithfully captures that the prior twin erased: the host is
**fallible**, failures **defer-and-continue**, and the abort discards the **whole
block** (not per-frame). What stays abstract: cells are `Vec<i64>` (not the real
durable subtree paths), and a frame is a single cell-write (a one-step stand-in
for `revert_frame`'s `store_delete`/`store_move` sequence — the per-frame
internal partial-progress is abstracted to "the working copy is corrupted and
discarded"). The load-bearing safety claim — **no host failure can corrupt the
committed store** — is proved over the real deferred-error/no-promotion control
discipline.

**Residual to lift toward Tier A:** model the full `revert_frame` body (the
`store_delete` loop + `store_move`) cell-by-cell so the partial-progress is
explicit, then the real `interpret`/runtime via MIR-UNIFY.
