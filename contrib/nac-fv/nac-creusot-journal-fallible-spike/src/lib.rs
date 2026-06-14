//! Creusot spike — **H1: atomicity survives a FALLIBLE host** (audit
//! 2026-06-14).
//!
//! The existing journal twin (`nac-creusot-journal-spike`/atom-spike) models the
//! host store ops as **infallible** — but the real `revert_frame`
//! (`tezosx-journal/src/michelson_journal.rs`) is `-> Result<(), RuntimeError>`
//! and propagates `host.store_delete(..)?` / `host.store_move(..)?` errors. At
//! the revm seam those errors are **deferred** (`deferred_error.get_or_insert`,
//! first-error-wins) and **execution continues**; the deferred error is checked
//! only at the top of the transaction (`revm/src/lib.rs`), which aborts the
//! whole block. The audit (H1) flagged: a `store_move` failing *mid-`revert_frame`*
//! leaves the durable store **partially reverted**, and an arbitrary number of
//! later frames run against that corrupted state before the abort — none of
//! which the infallible-host proof covers.
//!
//! This spike closes H1 at model fidelity, faithfully to the real discipline:
//! the block runs on a **working copy** of the durable store; host writes are
//! **fallible** (a failing write leaves the working copy in an UNSPECIFIED,
//! possibly partial state — exactly the `?` early-return); the first failure
//! sets a deferred flag and execution **continues** (later frames keep mutating
//! the working copy); at block end the working copy is **promoted** to the
//! observable durable store ONLY if no failure occurred — on any failure the
//! block **aborts** and the durable store is left at its pre-block value (no
//! promotion — faithful to the flush-at-promotion / 5xx-abort model, A15/NAC-J6).
//!
//! **Theorem (`run_block`):** if ANY host write failed during the block, the
//! post-block observable durable state is **exactly the pre-block state** —
//! regardless of how the failed revert and every subsequent frame corrupted the
//! working copy. Partial-revert state never escapes to the committed store.

use creusot_std::prelude::*;

/// One durable cell-write on the block's WORKING copy, faithful to a fallible
/// host `store_set`: on success cell `i` becomes `v`; on host error it returns
/// `false` and the working copy is left **unspecified** (the `?` early-return in
/// the real `revert_frame` can leave the durable subtree partially reverted).
#[ensures(result == (host_ok && i@ < w@.len()))]
#[ensures(result ==> (^w)@ == w@.set(i@, v))]
#[ensures((^w)@.len() == w@.len())] // a cell write never changes the cell count
fn host_set(w: &mut Vec<i64>, i: usize, v: i64, host_ok: bool) -> bool {
    if host_ok && i < w.len() {
        w[i] = v;
        true
    } else {
        // host error: return Err (here `false`) — `^w` left unspecified/partial.
        false
    }
}

/// The third field of a frame: whether the host write succeeds.
#[logic]
pub fn fok(f: (usize, i64, bool)) -> bool {
    pearlite! { f.2 }
}

/// Run one block over the durable store `pre`. Each frame is a single durable
/// write `(idx, val, host_ok)` (a one-step stand-in for `revert_frame`'s
/// `store_delete`/`store_move`). Deferred-error discipline: the first host
/// failure flips `all_ok` and execution **continues**; the working copy is
/// promoted only if `all_ok`, else the block aborts and `pre` is returned
/// unchanged.
///
/// **H1 safety:** if any frame's host write failed, the returned (observable,
/// committed) durable state equals `pre` exactly — the corrupted working copy is
/// discarded, never promoted.
#[requires(forall<j: Int> 0 <= j && j < frames@.len() ==> (frames@[j]).0@ < pre@.len())]
#[ensures((forall<j: Int> 0 <= j && j < frames@.len() ==> fok(frames@[j]))
          || result@ == pre@)]
pub fn run_block(pre: &[i64], frames: &[(usize, i64, bool)]) -> Vec<i64> {
    let mut working: Vec<i64> = pre.to_vec();
    let mut all_ok = true;
    let mut k = 0;
    #[invariant(k@ <= frames@.len())]
    #[invariant(working@.len() == pre@.len())]
    #[invariant(all_ok == (forall<j: Int> 0 <= j && j < k@ ==> fok(frames@[j])))]
    while k < frames.len() {
        let (i, v, host_ok) = frames[k];
        if !host_set(&mut working, i, v, host_ok) {
            // deferred-and-continue: record the failure but keep running.
            all_ok = false;
        }
        k += 1;
    }
    if all_ok {
        working // promote the working copy (block committed cleanly)
    } else {
        pre.to_vec() // block abort: no promotion — durable store stays `pre`
    }
}
