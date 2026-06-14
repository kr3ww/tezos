//! Creusot spike — **H5 / A14: `ensure_alias`'s durable writes are journaled**
//! (the "second un-journaled durable writer" audit hole) — closed at model
//! fidelity (audit 2026-06-14).
//!
//! The audit (H5) flagged `ensure_alias`
//! (`tezosx-tezos-runtime/src/lib.rs:995`) as a **second durable writer** on the
//! cross-runtime path (besides `cross_runtime_transfer`), and asked whether its
//! writes are covered by a journal snapshot — A14's open-to-snapshot window
//! discipline: *no durable write may land before the snapshot is taken*, else
//! `revert_frame` silently keeps it.
//!
//! Reading the real `ensure_alias` answers it, branch by branch:
//!
//!   - **Branch 1** (`get_origin_at == Some(Alias)`, `:1050`) returns early at
//!     `:1051` — **before** the checkpoint and with **no durable write**.
//!   - **Native** (`:1053`) returns `Err` — **no durable write**.
//!   - Otherwise the function takes its **own** Michelson checkpoint at `:1062`
//!     (`journal.michelson.checkpoint(host, &world_state)`) — capturing the
//!     snapshot **before** any write — and only then:
//!   - **Branch 2** (forwarder exists, `:1074`): one durable write
//!     `set_origin_at` (`:1079`), **after** the checkpoint.
//!   - **Branch 3** (full materialization, `:1083`): `init_alias_implementation`
//!     (`:1093`) + `originate_contract` (`:1172`) + the `Origin::Alias`
//!     classification — all **after** the checkpoint.
//!
//! The checkpoint at `:1062` is *unpaired* inside `ensure_alias`: its journal
//! entries stay on the **shared** `journal.michelson`, so the enclosing CRAC
//! frame's `revert_frame` drains/undoes them on failure (`:1194` comment).
//!
//! So the H5/A14 properties are:
//!   1. **Journaling discipline** — on every control-flow path, every durable
//!      write is preceded by the checkpoint (no un-journaled write exists).
//!   2. **A14 window** — the snapshot captured at the checkpoint equals the
//!      entry durable state (nothing writes before the snapshot).
//!   3. **Revert safety** — reverting to that snapshot restores the entry state
//!      exactly, so the second writer's durable effect cannot survive a revert.
//!
//! This spike proves all three, faithful to the branch structure, with **no
//! `#[trusted]`**. (Tier B: durable store as a flat cell vector; the journal
//! snapshot as a captured copy of the had-values; the `checkpointed` flag
//! witnesses A14's window discipline.)

use creusot_std::prelude::*;

/// Faithful model of the durable-write surface `ensure_alias` operates on, plus
/// the journal discipline: `checkpointed` becomes true only when the Michelson
/// checkpoint (`:1062`) is taken, and `snap` records the had-values it captured.
pub struct Aliasing {
    /// The durable store (flat cell vector).
    pub durable: Vec<i64>,
    /// Whether the Michelson checkpoint has been taken (`:1062`).
    pub checkpointed: bool,
    /// The snapshot captured at the checkpoint (the journal's had-values).
    pub snap: Vec<i64>,
}

impl Aliasing {
    /// `journal.michelson.checkpoint(host, &world_state)` (`:1062`): capture the
    /// snapshot. **Writes no durable cell**; records `durable@` as the snapshot.
    /// Faithful: A7 takes the snapshot from the current durable state.
    #[requires(!self.checkpointed)]
    #[ensures((^self).checkpointed)]
    #[ensures((^self).durable@ == self.durable@)] // checkpoint writes no durable cell
    #[ensures((^self).snap@ == self.durable@)] // snapshot == state at checkpoint
    pub fn checkpoint(&mut self) {
        let mut s: Vec<i64> = Vec::new();
        let mut k = 0;
        #[invariant(s@.len() == k@)]
        #[invariant(k@ <= self.durable@.len())]
        #[invariant(forall<j: Int> 0 <= j && j < k@ ==> s@[j] == self.durable@[j])]
        while k < self.durable.len() {
            s.push(self.durable[k]);
            k += 1;
        }
        self.snap = s;
        self.checkpointed = true;
    }

    /// `set_origin_at` / `originate_contract`'s durable write. **The journaling
    /// discipline is the precondition `self.checkpointed`** — a write is only
    /// admissible once the checkpoint has captured the snapshot. Discharging this
    /// on every `ensure_alias` branch IS the "no un-journaled writer" proof.
    #[requires(self.checkpointed)] // <-- A14: a write must be journaled (checkpoint taken first)
    #[requires(i@ < self.durable@.len())]
    #[ensures((^self).checkpointed)]
    #[ensures((^self).snap@ == self.snap@)] // the captured snapshot is preserved across writes
    #[ensures((^self).durable@ == self.durable@.set(i@, v))]
    pub fn write(&mut self, i: usize, v: i64) {
        self.durable[i] = v;
    }

    /// `revert_frame`: restore the journaled snapshot into the durable store.
    /// Faithful shape: the post-revert durable store equals the captured snapshot
    /// (the journal's had-values), regardless of the writes performed after the
    /// checkpoint.
    #[requires(self.checkpointed)]
    #[ensures((^self).durable@ == self.snap@)]
    pub fn revert(&mut self) {
        let mut d: Vec<i64> = Vec::new();
        let mut k = 0;
        #[invariant(d@.len() == k@)]
        #[invariant(k@ <= self.snap@.len())]
        #[invariant(forall<j: Int> 0 <= j && j < k@ ==> d@[j] == self.snap@[j])]
        while k < self.snap.len() {
            d.push(self.snap[k]);
            k += 1;
        }
        self.durable = d;
    }
}

/// The three branch outcomes of `ensure_alias`, selected by the `get_origin_at`
/// and `exists` reads (which are pure reads, performed before any write).
pub enum Branch {
    /// Branch 1 (`:1050`): already classified as alias — early return, no write.
    AlreadyAlias,
    /// Branch 2 (`:1074`): forwarder exists, classification empty — one write.
    ForwarderExists,
    /// Branch 3 (`:1083`): full materialization — seed + originate + classify.
    FullMaterialize,
}

/// Faithful model of `ensure_alias`'s control flow. The reads (`get_origin_at`,
/// `exists`) are modelled by the `branch` selector; the writes are the durable
/// mutations each branch performs (`a`/`va` = classification or seed, `b`/`vb` =
/// forwarder storage, `c`/`vc` = classification in Branch 3) standing for the
/// real `set_origin_at` / `originate_contract` writes.
///
/// **Two theorems, stated unconditionally:**
///   - **A14 window:** if the checkpoint was taken, its snapshot equals the
///     entry durable state (no write in the open-to-snapshot window).
///   - **No-write branch:** if no checkpoint was taken, the durable store is
///     unchanged (Branch 1 writes nothing).
/// Together with `write`'s `checkpointed` precondition (discharged on every
/// branch = no un-journaled write), these are the H5/A14 deliverable.
#[requires(!state.checkpointed)]
#[requires(a@ < state.durable@.len() && b@ < state.durable@.len() && c@ < state.durable@.len())]
#[ensures((^state).checkpointed ==> (^state).snap@ == state.durable@)] // A14 window: snapshot == entry
#[ensures(!(^state).checkpointed ==> (^state).durable@ == state.durable@)] // no-checkpoint ⟹ no write
pub fn ensure_alias(state: &mut Aliasing, branch: Branch, a: usize, b: usize, c: usize,
                    va: i64, vb: i64, vc: i64) {
    let entry = snapshot!(state.durable@);
    match branch {
        Branch::AlreadyAlias => {
            // get_origin_at == Some(Alias): return Ok before the checkpoint.
            // No checkpoint, no durable write.
        }
        Branch::ForwarderExists => {
            proof_assert!(state.durable@ == *entry); // nothing written in the window
            state.checkpoint(); // :1062 — snapshot captured == entry
            proof_assert!(state.snap@ == *entry);
            state.write(a, va); // :1079 set_origin_at — journaled (checkpointed holds)
        }
        Branch::FullMaterialize => {
            proof_assert!(state.durable@ == *entry); // nothing written in the window
            state.checkpoint(); // :1062 — snapshot captured == entry
            proof_assert!(state.snap@ == *entry);
            state.write(a, va); // :1093 init_alias_implementation seed
            state.write(b, vb); // :1172 originate_contract forwarder storage
            state.write(c, vc); // Origin::Alias classification (same originate call)
        }
    }
}

/// **Safety corollary: the alias path's writes are fully revertible.** Run
/// `ensure_alias`, then (the failure path) let the enclosing CRAC frame revert.
/// Because the captured snapshot equals the entry state (A14 window) and every
/// write came after the checkpoint, the revert restores the entry durable state
/// **exactly** — `ensure_alias`'s second-writer durable effect cannot survive a
/// revert, so it opens no atomicity hole.
#[requires(!state.checkpointed)]
#[requires(a@ < state.durable@.len() && b@ < state.durable@.len() && c@ < state.durable@.len())]
#[ensures((^state).durable@ == state.durable@)] // after run-then-revert, durable == entry
pub fn ensure_alias_then_revert(state: &mut Aliasing, branch: Branch, a: usize, b: usize,
                                c: usize, va: i64, vb: i64, vc: i64) {
    ensure_alias(state, branch, a, b, c, va, vb, vc);
    if state.checkpointed {
        // write-branch: snap@ == entry (A14 window) ⟹ revert restores entry.
        state.revert();
    }
    // else Branch 1: no checkpoint ⟹ durable unchanged ⟹ already == entry.
}
