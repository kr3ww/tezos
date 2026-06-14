//! Creusot spike — **journaled cross-runtime crossing: commit-functional /
//! revert-atomic dichotomy, with `burned` threaded** (deep-end Path B, 2026-06-15).
//!
//! This is the crossing-level analog of the primitive unification: it proves, on
//! the **real `CracValToMich` journaling shape** (`nac-creusot-atom-spike`'s
//! `serve`: `checkpoint` → value legs → body outcome → `commit` *or* `revert`),
//! the dichotomy that combines **functional-success with atomicity** in one
//! statement:
//!
//!   - **commit** (body `Applied` + burned-headroom): the value crossing's effect
//!     is *realized exactly* — source `− amt`, destination `+ (amt − dust)`, every
//!     other cell unchanged, and `burned += dust`;
//!   - **revert** (body failed, or no headroom): the **whole** frame is undone —
//!     the ledger is restored byte-for-byte and `burned` is unchanged (atomic).
//!
//! The value legs use the now-functional `ledger_transfer`/`ledger_burn` shape
//! (debit `amt`, credit `amt`, burn `dust` from the destination = net
//! `+(amt − dust)`). The body is modelled **ledger-neutral** (a callee that moves
//! no value of its own) for the commit functional statement; the revert (atomic)
//! statement holds for **any** body outcome, since revert restores the snapshot
//! taken before the legs. (Tier B: `Vec<u64>` ledger — `atom-spike`'s `ledger`
//! shape; `burned` the realized-dust counter, cf. ATOM-3; no `#[trusted]`.)

use creusot_std::prelude::*;

/// A cross-runtime frame: the value ledger + the realized-dust counter.
pub struct Crossing {
    pub ledger: Vec<u64>,
    pub burned: u64,
}

pub enum Outcome {
    Applied,
    Reverted,
}

/// Snapshot a ledger view into a fresh vector (the `checkpoint` copy / `revert`
/// restore primitive — element-wise, no `clone` axiom).
#[ensures(result@ == v@)]
fn copy(v: &[u64]) -> Vec<u64> {
    let mut out: Vec<u64> = Vec::new();
    let mut k = 0;
    #[invariant(out@.len() == k@)]
    #[invariant(k@ <= v@.len())]
    #[invariant(forall<j: Int> 0 <= j && j < k@ ==> out@[j] == v@[j])]
    while k < v.len() {
        out.push(v[k]);
        k += 1;
    }
    out
}

impl Crossing {
    /// The value legs of a crossing: debit `amt` from `from`, credit `amt` to
    /// `to`, then burn `dust` from `to` — net `from −amt`, `to +(amt−dust)`.
    /// (`ledger_transfer` ∘ `ledger_burn`, now with functional content.)
    #[requires(from@ < self.ledger@.len())]
    #[requires(to@ < self.ledger@.len())]
    #[requires(from@ != to@)]
    #[requires(dust@ <= amt@)]
    #[ensures((^self).ledger@.len() == self.ledger@.len())]
    #[ensures((^self).burned == self.burned)]
    #[ensures(result == (self.ledger@[from@]@ >= amt@ && self.ledger@[to@]@ <= u64::MAX@ - amt@))]
    #[ensures(result ==> (^self).ledger@[from@]@ == self.ledger@[from@]@ - amt@)]
    #[ensures(result ==> (^self).ledger@[to@]@ == self.ledger@[to@]@ + amt@ - dust@)]
    #[ensures(result ==> forall<i: Int> 0 <= i && i < self.ledger@.len()
              && i != from@ && i != to@ ==> (^self).ledger@[i] == self.ledger@[i])]
    #[ensures(!result ==> (^self).ledger@ == self.ledger@)]
    fn value_legs(&mut self, from: usize, to: usize, amt: u64, dust: u64) -> bool {
        let a = self.ledger[from];
        let b = self.ledger[to];
        if a < amt || b > u64::MAX - amt {
            return false; // transfer guard (debit funded, credit no overflow)
        }
        // dust <= amt <= b + amt, so the burn from `to` is always funded.
        self.ledger[from] = a - amt;
        self.ledger[to] = b + amt - dust;
        true
    }
}

/// **A journaled cross-runtime crossing with a ledger-neutral body.** Mirrors
/// `CracValToMich`: snapshot the ledger, apply the value legs, run the body
/// (its outcome is `body_applied`), then `commit` (keep the state, realize the
/// dust) or `revert` (restore the snapshot, un-realize) — `catch` decides whether
/// a reverted crossing still continues, but the durable effect is the same.
///
/// **Dichotomy proved:**
///   - `Applied` ⟹ `from −amt`, `to +(amt−dust)`, all else unchanged,
///     `burned += dust`;
///   - `Reverted` ⟹ ledger restored to its pre-crossing value, `burned`
///     unchanged (atomic — the whole frame undone).
#[requires(from@ < c.ledger@.len())]
#[requires(to@ < c.ledger@.len())]
#[requires(from@ != to@)]
#[requires(dust@ <= amt@)]
#[ensures((^c).ledger@.len() == c.ledger@.len())]
#[ensures(match result {
    Outcome::Applied => {
        (^c).ledger@[from@]@ == c.ledger@[from@]@ - amt@
        && (^c).ledger@[to@]@ == c.ledger@[to@]@ + amt@ - dust@
        && (^c).burned@ == c.burned@ + dust@
        && (forall<i: Int> 0 <= i && i < c.ledger@.len()
            && i != from@ && i != to@ ==> (^c).ledger@[i] == c.ledger@[i])
    }
    Outcome::Reverted => (^c).ledger@ == c.ledger@ && (^c).burned == c.burned,
})]
pub fn crossing(c: &mut Crossing, from: usize, to: usize, amt: u64, dust: u64,
                body_applied: bool) -> Outcome {
    let snap = copy(&c.ledger); // checkpoint: capture the pre-crossing ledger
    let pre_burned = c.burned;
    if !c.value_legs(from, to, amt, dust) {
        // legs failed (underfunded/overflow): revert the frame.
        c.ledger = copy(&snap);
        return Outcome::Reverted;
    }
    if body_applied && c.burned <= u64::MAX - dust {
        // crossing commits: keep the post-legs ledger; realize the dust.
        c.burned = c.burned + dust;
        Outcome::Applied
    } else {
        // body failed (or burned headroom exhausted): revert wholesale.
        c.ledger = copy(&snap);
        c.burned = pre_burned;
        Outcome::Reverted
    }
}
