//! NAC A8* — revm `JournalInner`'s replay-undo discipline satisfies
//! IFACE-EJ (proving-session target: shrink A8* from "prod behaves like
//! the snapshot reference model" to recopy faithfulness).
//!
//! Recopy of revm-context 15.0.0 `src/journal/inner.rs:577-614`
//! (`checkpoint` = indices only, no state copy; `checkpoint_commit` =
//! depth decrement ONLY — journal entries stay; `checkpoint_revert` =
//! `journal.drain(checkpoint.journal_i..).rev().for_each(revert)`), plus
//! BOTH undo shapes of `JournalEntry::revert` (revm-context-interface
//! 16.0.0 `src/journaled_state/entry.rs:310-415`):
//!  - had-value restore (StorageChanged / BalanceChange / NonceChange);
//!  - INVERSE ARITHMETIC (`BalanceTransfer`: `from += balance;
//!    to -= balance`) — whose prod comment "we don't need to check
//!    overflow and underflow" is HERE a proof obligation (`wf_i`),
//!    discharged because reverse replay order makes every undo step
//!    land exactly on a historical state.
//! Audited patches (P-ledger in SPIKE-FINDINGS): `drain().rev()`
//! rewritten as a pop loop (same traversal order: last entry first);
//! side queues (logs, selfdestructed) and transient storage out of
//! scope.
#![cfg_attr(not(creusot), allow(unused))]
#![recursion_limit = "512"]
use creusot_std::logic::{Int, Seq};
use creusot_std::prelude::*;

/// Journal entry, both prod undo shapes (`entry.rs:355-411` /
/// `entry.rs:362-368`).
pub enum EntryK {
    /// Restore a recorded previous value.
    Had { slot: usize, had: u64 },
    /// Undo a transfer by inverse arithmetic.
    Xfer { from: usize, to: usize, amt: u64 },
    /// Undo a cold→warm transition: unconditional reset
    /// (`AccountWarmed` revert = `mark_cold`, `entry.rs:317-319`).
    Warm { slot: usize },
    /// Undo a nonce bump: SATURATING decrement
    /// (`NonceBump` revert, `entry.rs:375-378`).
    Bump { slot: usize },
}

/// The journaled state: a flat account/slot space (`EvmState` collapsed
/// to one indexed region), the entry journal, and revm's frame depth.
pub struct EvmJournal {
    pub state: Vec<u64>,
    pub journal: Vec<EntryK>,
    pub depth: u64,
}

/// prod: `JournalCheckpoint { log_i, journal_i, selfdestructed_i }` —
/// CALLER-HELD, by value (unlike the Michelson journal's internal
/// checkpoint stack). Side-queue indices out of scope.
pub struct Ckpt {
    pub journal_i: usize,
}

/// Every journal entry indexes inside the state (write-time guarantee).
#[logic]
pub fn entry_ok(e: EntryK, n: Int) -> bool {
    pearlite! {
        match e {
            EntryK::Had { slot, had: _ } => slot@ < n,
            EntryK::Xfer { from, to, amt: _ } => from@ < n && to@ < n,
            EntryK::Warm { slot } => slot@ < n,
            EntryK::Bump { slot } => slot@ < n,
        }
    }
}

#[logic]
pub fn inv_e(j: EvmJournal) -> bool {
    pearlite! {
        forall<i: Int> 0 <= i && i < j.journal@.len()
            ==> entry_ok(j.journal@[i], j.state@.len())
    }
}

/// Int view of the state (Pearlite has no Int → u64 construction, so
/// the whole undo algebra lives at `Seq<Int>` level).
#[logic]
#[variant(s.len())]
pub fn ints(s: Seq<u64>) -> Seq<Int> {
    pearlite! {
        if s.len() == 0 {
            Seq::empty()
        } else {
            ints(s.subsequence(0, s.len() - 1)).push_back(s[s.len() - 1]@)
        }
    }
}

#[logic]
#[variant(s.len())]
#[ensures(ints(s).len() == s.len())]
#[ensures(forall<i: Int> 0 <= i && i < s.len() ==> ints(s)[i] == s[i]@)]
pub fn lemma_ints_get(s: Seq<u64>) {
    pearlite! {
        if s.len() == 0 {
        } else {
            lemma_ints_get(s.subsequence(0, s.len() - 1))
        }
    }
}

/// One undo step of entry `e` over an Int state.
#[logic]
pub fn undo1(t: Seq<Int>, e: EntryK) -> Seq<Int> {
    pearlite! {
        match e {
            EntryK::Had { slot, had } => t.set(slot@, had@),
            EntryK::Xfer { from, to, amt } => {
                // prod order (`entry.rs:362-368`): from += amt, THEN
                // to -= amt — when from == to the to-read sees the
                // updated slot (sequential get_mut), mirrored by the
                // nested set.
                let t1 = t.set(from@, t[from@] + amt@);
                t1.set(to@, t1[to@] - amt@)
            }
            EntryK::Warm { slot } => t.set(slot@, 0),
            EntryK::Bump { slot } =>
                t.set(slot@, if t[slot@] >= 1 { t[slot@] - 1 } else { 0 }),
        }
    }
}

/// In-bounds condition of one undo step (what prod's "no overflow
/// check needed" comment asserts).
#[logic]
pub fn ok1(t: Seq<Int>, e: EntryK) -> bool {
    pearlite! {
        match e {
            EntryK::Had { slot: _, had: _ } => true,
            EntryK::Xfer { from, to, amt } => {
                let t1 = t.set(from@, t[from@] + amt@);
                t[from@] + amt@ <= u64::MAX@ && t1[to@] - amt@ >= 0
            }
            EntryK::Warm { slot: _ } => true,
            EntryK::Bump { slot: _ } => true,
        }
    }
}

/// Reverse replay of the journal range `[lo, hi)` — the denotation of
/// prod's `drain(..).rev().for_each(revert)`: the LAST entry first.
#[logic]
#[variant(hi - lo)]
pub fn undo_i(t: Seq<Int>, j: Seq<EntryK>, lo: Int, hi: Int) -> Seq<Int> {
    pearlite! {
        if hi <= lo {
            t
        } else {
            undo_i(undo1(t, j[hi - 1]), j, lo, hi - 1)
        }
    }
}

/// Every step of the reverse replay is in u64 bounds.
#[logic]
#[variant(hi - lo)]
pub fn wf_i(t: Seq<Int>, j: Seq<EntryK>, lo: Int, hi: Int) -> bool {
    pearlite! {
        if hi <= lo {
            true
        } else {
            ok1(t, j[hi - 1]) && wf_i(undo1(t, j[hi - 1]), j, lo, hi - 1)
        }
    }
}

/// `undo_i` composes across a midpoint (the algebra behind
/// commit-keeps-entries, I-14), and so does `wf_i`.
#[logic]
#[variant(hi - mid)]
#[requires(lo <= mid && mid <= hi)]
#[ensures(undo_i(t, j, lo, hi) == undo_i(undo_i(t, j, mid, hi), j, lo, mid))]
#[ensures(wf_i(t, j, lo, hi)
          == (wf_i(t, j, mid, hi) && wf_i(undo_i(t, j, mid, hi), j, lo, mid)))]
pub fn lemma_undo_split(t: Seq<Int>, j: Seq<EntryK>, lo: Int, mid: Int, hi: Int) {
    pearlite! {
        if hi <= mid {
        } else {
            lemma_undo_split(undo1(t, j[hi - 1]), j, lo, mid, hi - 1)
        }
    }
}

/// `undo_i`/`wf_i` read only the entries in `[lo, hi)`.
#[logic]
#[variant(hi - lo)]
#[requires(forall<i: Int> lo <= i && i < hi ==> j1[i] == j2[i])]
#[ensures(undo_i(t, j1, lo, hi) == undo_i(t, j2, lo, hi))]
#[ensures(wf_i(t, j1, lo, hi) == wf_i(t, j2, lo, hi))]
pub fn lemma_undo_congr(t: Seq<Int>, j1: Seq<EntryK>, j2: Seq<EntryK>, lo: Int, hi: Int) {
    pearlite! {
        if hi <= lo {
        } else {
            lemma_undo_congr(undo1(t, j1[hi - 1]), j1, j2, lo, hi - 1)
        }
    }
}

impl EvmJournal {
    /// The had-value write shape (`set_storage`/balance/nonce updates):
    /// journal the previous value, then write.
    #[check(terminates)]
    #[requires(inv_e(*self))]
    #[requires(slot@ < self.state@.len())]
    #[ensures(inv_e(^self))]
    #[ensures(ints((^self).state@) == ints(self.state@).set(slot@, v@))]
    #[ensures((^self).state@.len() == self.state@.len())]
    #[ensures((^self).journal@.len() == self.journal@.len() + 1)]
    #[ensures(forall<i: Int> 0 <= i && i < self.journal@.len()
              ==> (^self).journal@[i] == self.journal@[i])]
    #[ensures(ok1(ints((^self).state@), (^self).journal@[self.journal@.len()])
              && undo1(ints((^self).state@), (^self).journal@[self.journal@.len()])
                 == ints(self.state@))]
    #[ensures((^self).depth == self.depth)]
    pub fn write(&mut self, slot: usize, v: u64) {
        let s0 = snapshot!(self.state@);
        let had = self.state[slot];
        self.journal.push(EntryK::Had { slot, had });
        self.state[slot] = v;
        proof_assert!(lemma_ints_get(*s0); true);
        proof_assert!(lemma_ints_get(self.state@); true);
        proof_assert!(ints(self.state@).ext_eq(ints(*s0).set(slot@, v@)));
        proof_assert!(ints(*s0).set(slot@, v@).set(slot@, s0[slot@]@).ext_eq(ints(*s0)));
    }

    /// The transfer shape (the `transfer`/`balance_transfer` pattern):
    /// balance check, move the value, journal ONE `BalanceTransfer`
    /// entry. The supply-bound requires mirrors prod's U256 headroom.
    #[check(terminates)]
    #[requires(inv_e(*self))]
    #[requires(from@ < self.state@.len() && to@ < self.state@.len())]
    #[requires(from@ != to@)]
    #[requires(self.state@[from@]@ >= amt@)]
    #[requires(self.state@[to@]@ + amt@ <= u64::MAX@)]
    #[ensures(inv_e(^self))]
    #[ensures((^self).state@.len() == self.state@.len())]
    #[ensures((^self).journal@.len() == self.journal@.len() + 1)]
    #[ensures(forall<i: Int> 0 <= i && i < self.journal@.len()
              ==> (^self).journal@[i] == self.journal@[i])]
    #[ensures(ok1(ints((^self).state@), (^self).journal@[self.journal@.len()])
              && undo1(ints((^self).state@), (^self).journal@[self.journal@.len()])
                 == ints(self.state@))]
    #[ensures((^self).depth == self.depth)]
    pub fn transfer(&mut self, from: usize, to: usize, amt: u64) {
        let s0 = snapshot!(self.state@);
        let bal_from = self.state[from];
        self.state[from] = bal_from - amt;
        let m = snapshot!(self.state@);
        let bal_to = self.state[to];
        self.state[to] = bal_to + amt;
        self.journal.push(EntryK::Xfer { from, to, amt });
        proof_assert!(lemma_ints_get(*s0); true);
        proof_assert!(lemma_ints_get(*m); true);
        proof_assert!(lemma_ints_get(self.state@); true);
        proof_assert!(ints(*m).ext_eq(ints(*s0).set(from@, s0[from@]@ - amt@)));
        proof_assert!(ints(self.state@).ext_eq(ints(*m).set(to@, m[to@]@ + amt@)));
        // the inverse arithmetic lands exactly on the pre-state:
        proof_assert!({
            let tf = ints(self.state@);
            let u1 = tf.set(from@, tf[from@] + amt@);
            u1.set(to@, u1[to@] - amt@).ext_eq(ints(*s0))
        });
    }

    /// The cold→warm transition (`load_account` pushes `AccountWarmed`
    /// only when the account WAS cold — the op IS the transition).
    #[check(terminates)]
    #[requires(inv_e(*self))]
    #[requires(slot@ < self.state@.len())]
    #[requires(self.state@[slot@]@ == 0)]
    #[ensures(inv_e(^self))]
    #[ensures((^self).state@.len() == self.state@.len())]
    #[ensures((^self).journal@.len() == self.journal@.len() + 1)]
    #[ensures(forall<i: Int> 0 <= i && i < self.journal@.len()
              ==> (^self).journal@[i] == self.journal@[i])]
    #[ensures(ok1(ints((^self).state@), (^self).journal@[self.journal@.len()])
              && undo1(ints((^self).state@), (^self).journal@[self.journal@.len()])
                 == ints(self.state@))]
    #[ensures((^self).depth == self.depth)]
    pub fn warm(&mut self, slot: usize) {
        let s0 = snapshot!(self.state@);
        self.journal.push(EntryK::Warm { slot });
        self.state[slot] = 1;
        proof_assert!(lemma_ints_get(*s0); true);
        proof_assert!(lemma_ints_get(self.state@); true);
        proof_assert!(ints(self.state@).ext_eq(ints(*s0).set(slot@, 1)));
        proof_assert!(ints(*s0).set(slot@, 1).set(slot@, 0).ext_eq(ints(*s0)));
    }

    /// The nonce bump (`nonce_bump_journal_entry` + increment; undo is
    /// a SATURATING decrement — exact here because post ≥ 1).
    #[check(terminates)]
    #[requires(inv_e(*self))]
    #[requires(slot@ < self.state@.len())]
    #[requires(self.state@[slot@]@ < u64::MAX@)]
    #[ensures(inv_e(^self))]
    #[ensures((^self).state@.len() == self.state@.len())]
    #[ensures((^self).journal@.len() == self.journal@.len() + 1)]
    #[ensures(forall<i: Int> 0 <= i && i < self.journal@.len()
              ==> (^self).journal@[i] == self.journal@[i])]
    #[ensures(ok1(ints((^self).state@), (^self).journal@[self.journal@.len()])
              && undo1(ints((^self).state@), (^self).journal@[self.journal@.len()])
                 == ints(self.state@))]
    #[ensures((^self).depth == self.depth)]
    pub fn bump(&mut self, slot: usize) {
        let s0 = snapshot!(self.state@);
        let n = self.state[slot];
        self.journal.push(EntryK::Bump { slot });
        self.state[slot] = n + 1;
        proof_assert!(lemma_ints_get(*s0); true);
        proof_assert!(lemma_ints_get(self.state@); true);
        proof_assert!(ints(self.state@).ext_eq(ints(*s0).set(slot@, s0[slot@]@ + 1)));
        proof_assert!(ints(self.state@)[slot@] >= 1);
        proof_assert!(ints(*s0).set(slot@, s0[slot@]@ + 1).set(slot@, s0[slot@]@)
            .ext_eq(ints(*s0)));
    }

    /// `checkpoint` (`inner.rs:577-586`): record the journal length,
    /// bump the depth — NO state copy. EJ-1 (capture mutates nothing)
    /// is this contract.
    #[check(terminates)]
    #[requires(inv_e(*self))]
    #[requires(self.depth@ < u64::MAX@)]
    #[ensures(inv_e(^self))]
    #[ensures(result.journal_i@ == self.journal@.len())]
    #[ensures((^self).state@ == self.state@)]
    #[ensures((^self).journal@ == self.journal@)]
    #[ensures((^self).depth@ == self.depth@ + 1)]
    pub fn checkpoint(&mut self) -> Ckpt {
        let c = Ckpt {
            journal_i: self.journal.len(),
        };
        self.depth = self.depth + 1;
        c
    }

    /// `checkpoint_commit` (`inner.rs:589-592`): depth decrement ONLY —
    /// the committed frame's entries STAY in the journal (I-14).
    #[check(terminates)]
    #[requires(inv_e(*self))]
    #[ensures(inv_e(^self))]
    #[ensures((^self).state@ == self.state@)]
    #[ensures((^self).journal@ == self.journal@)]
    #[ensures((^self).depth@ == if self.depth@ == 0 { 0 } else { self.depth@ - 1 })]
    pub fn checkpoint_commit(&mut self) {
        self.depth = self.depth.saturating_sub(1);
    }

    /// `checkpoint_revert` (`inner.rs:595-614`): truncate to the
    /// checkpoint and undo the drained entries in REVERSE order. The
    /// `wf_i` requires is prod's implicit no-overflow claim — callers
    /// (the frame protocol) provide it from the replay capital.
    #[check(terminates)]
    #[requires(inv_e(*self))]
    #[requires(c.journal_i@ <= self.journal@.len())]
    #[requires(wf_i(ints(self.state@), self.journal@, c.journal_i@, self.journal@.len()))]
    #[ensures(inv_e(^self))]
    #[ensures(ints((^self).state@)
              == undo_i(ints(self.state@), self.journal@, c.journal_i@, self.journal@.len()))]
    #[ensures((^self).state@.len() == self.state@.len())]
    #[ensures((^self).journal@ == self.journal@.subsequence(0, c.journal_i@))]
    #[ensures((^self).depth@ == if self.depth@ == 0 { 0 } else { self.depth@ - 1 })]
    pub fn checkpoint_revert(&mut self, c: Ckpt) {
        self.depth = self.depth.saturating_sub(1);
        let s0 = snapshot!(self.state@);
        let j0 = snapshot!(self.journal@);
        let n0 = snapshot!(self.journal@.len());
        #[variant(self.journal@.len() - c.journal_i@)]
        #[invariant(c.journal_i@ <= self.journal@.len() && self.journal@.len() <= *n0)]
        #[invariant(self.journal@ == j0.subsequence(0, self.journal@.len()))]
        #[invariant(self.state@.len() == s0.len())]
        #[invariant(wf_i(ints(self.state@), *j0, c.journal_i@, self.journal@.len()))]
        #[invariant(undo_i(ints(self.state@), *j0, c.journal_i@, self.journal@.len())
                    == undo_i(ints(*s0), *j0, c.journal_i@, *n0))]
        while self.journal.len() > c.journal_i {
            let e = match self.journal.pop() {
                Some(e) => e,
                None => return, // unreachable: len > journal_i >= 0
            };
            proof_assert!(self.journal@
                .ext_eq(j0.subsequence(0, self.journal@.len())));
            // the popped entry IS the original journal's entry at the
            // new length — the identity the undo step folds over.
            proof_assert!(e == j0[self.journal@.len()]);
            proof_assert!(lemma_ints_get(self.state@); true);
            match e {
                EntryK::Had { slot, had } => {
                    let st = snapshot!(self.state@);
                    self.state[slot] = had;
                    proof_assert!(lemma_ints_get(self.state@); true);
                    proof_assert!(ints(self.state@)
                        .ext_eq(ints(*st).set(slot@, had@)));
                }
                EntryK::Warm { slot } => {
                    // `AccountWarmed` revert = unconditional mark_cold
                    // (`entry.rs:317-319`).
                    let st = snapshot!(self.state@);
                    self.state[slot] = 0;
                    proof_assert!(lemma_ints_get(self.state@); true);
                    proof_assert!(ints(self.state@)
                        .ext_eq(ints(*st).set(slot@, 0)));
                }
                EntryK::Bump { slot } => {
                    // `NonceBump` revert = SATURATING decrement
                    // (`entry.rs:375-378`).
                    let st = snapshot!(self.state@);
                    let n = self.state[slot];
                    self.state[slot] = n.saturating_sub(1);
                    proof_assert!(lemma_ints_get(self.state@); true);
                    proof_assert!(ints(self.state@)
                        .ext_eq(ints(*st).set(slot@,
                            if st[slot@]@ >= 1 { st[slot@]@ - 1 } else { 0 })));
                }
                EntryK::Xfer { from, to, amt } => {
                    // prod (`entry.rs:362-368`): from += amt; to -= amt
                    // — no checked ops; `ok1` (from wf_i) bounds both.
                    let st = snapshot!(self.state@);
                    let bal_from = self.state[from];
                    self.state[from] = bal_from + amt;
                    let m = snapshot!(self.state@);
                    proof_assert!(lemma_ints_get(*m); true);
                    proof_assert!(ints(*m)
                        .ext_eq(ints(*st).set(from@, st[from@]@ + amt@)));
                    let bal_to = self.state[to];
                    self.state[to] = bal_to - amt;
                    proof_assert!(lemma_ints_get(self.state@); true);
                    proof_assert!(ints(self.state@)
                        .ext_eq(ints(*m).set(to@, m[to@]@ - amt@)));
                    proof_assert!(ints(self.state@)
                        == undo1(ints(*st), j0[self.journal@.len()]));
                }
            }
        }
        proof_assert!(self.journal@.ext_eq(j0.subsequence(0, c.journal_i@)));
    }
}

/// Frame-structured program over the journaled state — the op alphabet
/// the IFACE-EJ statements quantify over.
pub enum ProgE {
    Done,
    Fail,
    Write(usize, u64, Box<ProgE>),
    Transfer(usize, usize, u64, Box<ProgE>),
    Warm(usize, Box<ProgE>),
    Bump(usize, Box<ProgE>),
    Frame(Box<ProgE>, bool, Box<ProgE>),
}

pub enum OutE {
    Ok,
    Rev,
}

/// State-space accessors (keep the model guards expressible).
#[check(terminates)]
#[ensures(result@ == j.state@.len())]
pub fn state_len(j: &EvmJournal) -> usize {
    j.state.len()
}

#[check(terminates)]
#[requires(i@ < j.state@.len())]
#[ensures(result == j.state@[i@])]
pub fn state_get(j: &EvmJournal, i: usize) -> u64 {
    j.state[i]
}

/// The dispatch loop driving the recopied machinery. The KEY ensures is
/// the replay capital (I-13): the journal suffix this run appended,
/// reverse-replayed, restores the entry state — AND every step of that
/// replay is in u64 bounds (`wf_i`): prod's "no overflow check needed"
/// comment, as a machine-checked invariant.
#[check(terminates)]
#[variant(fuel@)]
#[requires(inv_e(*j))]
#[requires(j.depth@ + fuel@ <= u64::MAX@)]
#[ensures(inv_e(^j))]
#[ensures((^j).state@.len() == j.state@.len())]
#[ensures((^j).depth == j.depth)]
#[ensures((^j).journal@.len() >= j.journal@.len())]
#[ensures(forall<i: Int> 0 <= i && i < j.journal@.len()
          ==> (^j).journal@[i] == j.journal@[i])]
#[ensures(undo_i(ints((^j).state@), (^j).journal@, j.journal@.len(), (^j).journal@.len())
          == ints(j.state@))]
#[ensures(wf_i(ints((^j).state@), (^j).journal@, j.journal@.len(), (^j).journal@.len()))]
pub fn serve_e(j: &mut EvmJournal, p: &ProgE, fuel: u64) -> OutE {
    if fuel == 0 {
        return OutE::Rev;
    }
    match p {
        ProgE::Done => OutE::Ok,
        ProgE::Fail => OutE::Rev,
        ProgE::Write(slot, v, k) => {
            if *slot >= state_len(j) {
                return OutE::Rev; // model guard: out-of-space write refused
            }
            let n0 = snapshot!(j.journal@.len());
            j.write(*slot, *v);
            let sw = snapshot!(ints(j.state@));
            let e1 = snapshot!(j.journal@[*n0]);
            let r = serve_e(j, k, fuel - 1);
            proof_assert!(lemma_undo_split(
                ints(j.state@), j.journal@, *n0, *n0 + 1, j.journal@.len()); true);
            proof_assert!(j.journal@[*n0] == *e1);
            proof_assert!(undo_i(ints(j.state@), j.journal@, *n0 + 1, j.journal@.len())
                          == *sw);
            r
        }
        ProgE::Transfer(from, to, amt, k) => {
            if *from >= state_len(j) || *to >= state_len(j) || *from == *to {
                return OutE::Rev; // model guards (self-transfer excluded, PEJ)
            }
            if state_get(j, *from) < *amt {
                return OutE::Rev; // prod: balance check refuses the transfer
            }
            if u64::MAX - state_get(j, *to) < *amt {
                return OutE::Rev; // supply-bound guard (prod: U256 headroom)
            }
            let n0 = snapshot!(j.journal@.len());
            j.transfer(*from, *to, *amt);
            let sw = snapshot!(ints(j.state@));
            let e1 = snapshot!(j.journal@[*n0]);
            let r = serve_e(j, k, fuel - 1);
            proof_assert!(lemma_undo_split(
                ints(j.state@), j.journal@, *n0, *n0 + 1, j.journal@.len()); true);
            proof_assert!(j.journal@[*n0] == *e1);
            proof_assert!(undo_i(ints(j.state@), j.journal@, *n0 + 1, j.journal@.len())
                          == *sw);
            r
        }
        ProgE::Warm(slot, k) => {
            if *slot >= state_len(j) || state_get(j, *slot) != 0 {
                return OutE::Rev; // op = the cold-to-warm transition only
            }
            let n0 = snapshot!(j.journal@.len());
            j.warm(*slot);
            let sw = snapshot!(ints(j.state@));
            let e1 = snapshot!(j.journal@[*n0]);
            let r = serve_e(j, k, fuel - 1);
            proof_assert!(lemma_undo_split(
                ints(j.state@), j.journal@, *n0, *n0 + 1, j.journal@.len()); true);
            proof_assert!(j.journal@[*n0] == *e1);
            proof_assert!(undo_i(ints(j.state@), j.journal@, *n0 + 1, j.journal@.len())
                          == *sw);
            r
        }
        ProgE::Bump(slot, k) => {
            if *slot >= state_len(j) || state_get(j, *slot) == u64::MAX {
                return OutE::Rev;
            }
            let n0 = snapshot!(j.journal@.len());
            j.bump(*slot);
            let sw = snapshot!(ints(j.state@));
            let e1 = snapshot!(j.journal@[*n0]);
            let r = serve_e(j, k, fuel - 1);
            proof_assert!(lemma_undo_split(
                ints(j.state@), j.journal@, *n0, *n0 + 1, j.journal@.len()); true);
            proof_assert!(j.journal@[*n0] == *e1);
            proof_assert!(undo_i(ints(j.state@), j.journal@, *n0 + 1, j.journal@.len())
                          == *sw);
            r
        }
        ProgE::Frame(body, catch, k) => {
            let n0 = snapshot!(j.journal@.len());
            let s0 = snapshot!(ints(j.state@));
            // prod frame open (`journal.rs:320-324`, EVM half):
            let c = j.checkpoint();
            let r = serve_e(j, body, fuel - 1);
            let sb = snapshot!(ints(j.state@));
            let jb = snapshot!(j.journal@);
            let n1 = snapshot!(j.journal@.len());
            match r {
                OutE::Ok => {
                    // prod frame close, success (`journal.rs:327-333`):
                    // entries STAY — only the depth moves (I-14).
                    j.checkpoint_commit();
                    let r2 = serve_e(j, k, fuel - 1);
                    proof_assert!(lemma_undo_split(
                        ints(j.state@), j.journal@, *n0, *n1, j.journal@.len()); true);
                    proof_assert!(lemma_undo_congr(
                        *sb, j.journal@, *jb, *n0, *n1); true);
                    proof_assert!(undo_i(ints(j.state@), j.journal@, *n0, j.journal@.len())
                                  == *s0);
                    r2
                }
                OutE::Rev => {
                    // prod frame close, failure (`journal.rs:336-349`):
                    // drain-rev-undo back to the checkpoint; the body's
                    // replay capital IS the restoration AND the bounds.
                    j.checkpoint_revert(c);
                    proof_assert!(ints(j.state@) == *s0);
                    proof_assert!(j.journal@.len() == *n0);
                    proof_assert!(forall<i: Int> 0 <= i && i < *n0
                                  ==> j.journal@[i] == jb[i]);
                    if *catch {
                        serve_e(j, k, fuel - 1)
                    } else {
                        OutE::Rev
                    }
                }
            }
        }
    }
}

/// **A8*-EJ2 on the REAL replay mechanism, both undo shapes** — a
/// failing frame, closed by prod's `checkpoint_revert` drain, restores
/// the WHOLE state exactly (every slot) and leaves the journal at its
/// entry length — for ANY body program (writes, transfers, nested
/// committed/reverted frames), any state, any fuel. Committed children
/// keep their entries (I-14) and the outer drain replays THROUGH them;
/// every arithmetic undo step is in bounds (`wf_i` — prod's "no
/// overflow check needed", proved from reverse replay order).
#[check(terminates)]
#[requires(inv_e(*j))]
#[requires(j.depth@ + fuel@ + 1 <= u64::MAX@)]
#[ensures(inv_e(^j))]
#[ensures(match result {
    OutE::Rev =>
        (^j).state@ == j.state@
        && (^j).journal@.len() == j.journal@.len()
        && (forall<i: Int> 0 <= i && i < j.journal@.len()
            ==> (^j).journal@[i] == j.journal@[i]),
    OutE::Ok => true,
})]
#[ensures((^j).depth == j.depth)]
pub fn theorem_a8_ej2_frame_revert(j: &mut EvmJournal, body: &ProgE, fuel: u64) -> OutE {
    let s0 = snapshot!(j.state@);
    let n0 = snapshot!(j.journal@.len());
    let c = j.checkpoint();
    let r = serve_e(j, body, fuel);
    match r {
        OutE::Ok => {
            j.checkpoint_commit();
            OutE::Ok
        }
        OutE::Rev => {
            j.checkpoint_revert(c);
            proof_assert!(ints(j.state@) == ints(*s0));
            proof_assert!(lemma_ints_get(j.state@); true);
            proof_assert!(lemma_ints_get(*s0); true);
            proof_assert!(j.state@.ext_eq(*s0));
            OutE::Rev
        }
    }
}


// ===========================================================================
// PM1 increment — the ITERATIVE frame stack. Prod's handler runs an
// explicit frame-stack loop, not a recursion; this is the main remaining
// SHAPE gap of PM1. `serve_iter` drives the SAME journal with prod's
// loop shape and carries the same replay capital.
// ===========================================================================

/// One open frame on the interpreter stack: the continuation to run at
/// close, the catch flag, the caller-held checkpoint, and the GHOST
/// entry state (zero-sized at runtime — the proof's capital anchor).
pub struct Level {
    pub k: Box<ProgE>,
    pub catch: bool,
    pub c: Ckpt,
    pub entry: Snapshot<Seq<Int>>,
}

/// Previous checkpoint of the top level (the base for a singleton).
#[logic]
pub fn prev_c(s: Seq<Level>, base: Int) -> Int {
    pearlite! {
        if s.len() <= 1 { base } else { s[s.len() - 2].c.journal_i@ }
    }
}

/// Previous entry state of the top level (the run entry for a singleton).
#[logic]
pub fn prev_e(s: Seq<Level>, e0: Seq<Int>) -> Seq<Int> {
    pearlite! {
        if s.len() <= 1 { e0 } else { *s[s.len() - 2].entry }
    }
}

/// The stack-indexed capital chain, RECURSIVE from the top: each level's
/// journal segment reverse-replays its entry state into the level below
/// (down to the run's entry state `e0` at `base`), every step in
/// bounds. Push/pop are one definitional unfold each.
#[logic]
#[variant(s.len())]
pub fn chain(s: Seq<Level>, j: Seq<EntryK>, base: Int, e0: Seq<Int>) -> bool {
    pearlite! {
        if s.len() == 0 {
            true
        } else {
            chain(s.subsequence(0, s.len() - 1), j, base, e0)
            && base <= prev_c(s, base)
            && prev_c(s, base) <= s[s.len() - 1].c.journal_i@
            && undo_i(*s[s.len() - 1].entry, j,
                      prev_c(s, base), s[s.len() - 1].c.journal_i@)
               == prev_e(s, e0)
            && wf_i(*s[s.len() - 1].entry, j,
                    prev_c(s, base), s[s.len() - 1].c.journal_i@)
        }
    }
}

/// Chain congruence: the chain reads the journal only below the top
/// checkpoint — appends above it (and truncations down to it) preserve
/// it. Structural recursion instantiating `lemma_undo_congr` per level.
#[logic]
#[variant(s.len())]
#[requires(0 <= base)]
#[requires(chain(s, j1, base, e0))]
#[requires(forall<i: Int>
           0 <= i && i < (if s.len() > 0 { s[s.len() - 1].c.journal_i@ } else { 0 })
           ==> j1[i] == j2[i])]
#[ensures(chain(s, j2, base, e0))]
pub fn lemma_chain_congr(
    s: Seq<Level>,
    j1: Seq<EntryK>,
    j2: Seq<EntryK>,
    base: Int,
    e0: Seq<Int>,
) {
    pearlite! {
        if s.len() == 0 {
        } else {
            lemma_chain_congr(s.subsequence(0, s.len() - 1), j1, j2, base, e0);
            lemma_undo_congr(*s[s.len() - 1].entry, j1, j2,
                             prev_c(s, base), s[s.len() - 1].c.journal_i@)
        }
    }
}

/// **PM1 shape lift** — the replay capital carried by prod's EXECUTION
/// SHAPE: an iterative interpreter loop over an explicit frame stack
/// (push on `Frame`, pop on `Done`/`Fail`, fuel exhaustion unwinds
/// every open frame by revert — the OOG cascade). Same contract as the
/// recursive `serve_e`. Guards propagate as `Fail` (an early `Rev`
/// return would skip the unwind and leave the state unrestored).
#[check(terminates)]
#[requires(inv_e(*j))]
#[requires(j.depth@ + fuel@ <= u64::MAX@)]
#[ensures(inv_e(^j))]
#[ensures((^j).state@.len() == j.state@.len())]
#[ensures((^j).depth == j.depth)]
#[ensures((^j).journal@.len() >= j.journal@.len())]
#[ensures(forall<i: Int> 0 <= i && i < j.journal@.len()
          ==> (^j).journal@[i] == j.journal@[i])]
#[ensures(undo_i(ints((^j).state@), (^j).journal@, j.journal@.len(), (^j).journal@.len())
          == ints(j.state@))]
#[ensures(wf_i(ints((^j).state@), (^j).journal@, j.journal@.len(), (^j).journal@.len()))]
pub fn serve_iter(j: &mut EvmJournal, p0: Box<ProgE>, fuel: u64) -> OutE {
    let n0 = snapshot!(j.journal@.len());
    let e0 = snapshot!(ints(j.state@));
    let j0 = snapshot!(j.journal@);
    let d0 = snapshot!(j.depth@);
    proof_assert!(lemma_ints_get(j.state@); true);
    let mut cur: Box<ProgE> = p0;
    let mut stack: Vec<Level> = Vec::new();
    let mut steps: u64 = fuel;
    #[variant(steps@)]
    #[invariant(inv_e(*j))]
    #[invariant(j.state@.len() == e0.len())]
    #[invariant(j.depth@ == *d0 + stack@.len())]
    #[invariant(j.depth@ + steps@ <= u64::MAX@)]
    #[invariant(j.journal@.len() >= *n0)]
    #[invariant(forall<i: Int> 0 <= i && i < *n0 ==> j.journal@[i] == j0[i])]
    #[invariant(chain(stack@, j.journal@, *n0, *e0))]
    #[invariant(stack@.len() > 0
                ==> *n0 <= stack@[stack@.len() - 1].c.journal_i@
                    && stack@[stack@.len() - 1].c.journal_i@ <= j.journal@.len()
                    && undo_i(ints(j.state@), j.journal@,
                              stack@[stack@.len() - 1].c.journal_i@, j.journal@.len())
                       == *stack@[stack@.len() - 1].entry
                    && wf_i(ints(j.state@), j.journal@,
                            stack@[stack@.len() - 1].c.journal_i@, j.journal@.len()))]
    #[invariant(stack@.len() == 0
                ==> undo_i(ints(j.state@), j.journal@, *n0, j.journal@.len()) == *e0
                    && wf_i(ints(j.state@), j.journal@, *n0, j.journal@.len()))]
    while steps > 0 {
        steps = steps - 1;
        let st_pre = snapshot!(stack@);
        let next: Box<ProgE> = match *cur {
            ProgE::Done => match stack.pop() {
                None => return OutE::Ok,
                Some(level) => {
                    let Level { k, catch: _, c, entry } = level;
                    let ci = snapshot!(c.journal_i@);
                    let le = snapshot!(*entry);
                    let pc = snapshot!(if stack@.len() > 0
                        { stack@[stack@.len() - 1].c.journal_i@ } else { *n0 });
                    let _ = c;
                    proof_assert!(stack@.ext_eq(
                        st_pre.subsequence(0, st_pre.len() - 1)));
                    proof_assert!(prev_c(*st_pre, *n0) == *pc
                                  && prev_e(*st_pre, *e0)
                                     == (if stack@.len() > 0
                                         { *stack@[stack@.len() - 1].entry }
                                         else { *e0 })
                                  && *pc <= *ci);
                    // prod frame close, success: entries stay (I-14);
                    // the closed segment composes into the one below.
                    j.checkpoint_commit();
                    proof_assert!(undo_i(ints(j.state@), j.journal@, *ci,
                                         j.journal@.len()) == *le);
                    let _h1 = snapshot!(lemma_undo_split(ints(j.state@), j.journal@, *pc, *ci,
                        j.journal@.len()));
                    proof_assert!(chain(stack@, j.journal@, *n0, *e0));
                    proof_assert!(forall<i: Int> 0 <= i && i < *n0
                                  ==> j.journal@[i] == j0[i]);
                    k
                }
            },
            ProgE::Fail => match stack.pop() {
                None => return OutE::Rev,
                Some(level) => {
                    let Level { k, catch, c, entry } = level;
                    let ci = snapshot!(c.journal_i@);
                    let le = snapshot!(*entry);
                    let jpre = snapshot!(j.journal@);
                    let pc = snapshot!(if stack@.len() > 0
                        { stack@[stack@.len() - 1].c.journal_i@ } else { *n0 });
                    // prod frame close, failure: drain-rev-undo; the
                    // top segment's capital IS the restoration.
                    proof_assert!(stack@.ext_eq(
                        st_pre.subsequence(0, st_pre.len() - 1)));
                    proof_assert!(prev_c(*st_pre, *n0) == *pc
                                  && prev_e(*st_pre, *e0)
                                     == (if stack@.len() > 0
                                         { *stack@[stack@.len() - 1].entry }
                                         else { *e0 })
                                  && *pc <= *ci);
                    j.checkpoint_revert(c);
                    proof_assert!(ints(j.state@) == *le);
                    proof_assert!(j.journal@.len() == *ci);
                    proof_assert!(chain(stack@, *jpre, *n0, *e0));
                    proof_assert!(undo_i(*le, *jpre, *pc, *ci)
                                  == (if stack@.len() > 0
                                      { *stack@[stack@.len() - 1].entry }
                                      else { *e0 }));
                    let _h2 = snapshot!(lemma_undo_congr(*le, *jpre, j.journal@,
                                                   *pc, *ci));
                    proof_assert!(lemma_chain_congr(stack@, *jpre, j.journal@, *n0, *e0);
                                  true);
                    proof_assert!(chain(stack@, *jpre, *n0, *e0)
                                  ==> chain(stack@, j.journal@, *n0, *e0));
                    proof_assert!(chain(stack@, j.journal@, *n0, *e0));
                    proof_assert!(forall<i: Int> 0 <= i && i < *n0
                                  ==> j.journal@[i] == j0[i]);
                    if catch { k } else { Box::new(ProgE::Fail) }
                }
            },
            ProgE::Write(slot, v, k) => {
                if slot >= state_len(j) {
                    Box::new(ProgE::Fail) // guard: propagate as failure
                } else {
                    let jpre = snapshot!(j.journal@);
                    let spre = snapshot!(ints(j.state@));
                    let lpre = snapshot!(j.journal@.len());
                    let pc = snapshot!(if stack@.len() > 0
                        { stack@[stack@.len() - 1].c.journal_i@ } else { *n0 });
                    j.write(slot, v);
                    proof_assert!(undo_i(ints(j.state@), j.journal@, *lpre,
                                         j.journal@.len()) == *spre);
                    let _h4 = snapshot!(lemma_undo_split(ints(j.state@), j.journal@, *pc, *lpre,
                        j.journal@.len()));
                    let _h5 = snapshot!(lemma_undo_congr(*spre, *jpre, j.journal@,
                                                   *pc, *lpre));
                    proof_assert!(lemma_chain_congr(stack@, *jpre, j.journal@, *n0, *e0);
                                  true);
                    proof_assert!(chain(stack@, *jpre, *n0, *e0)
                                  ==> chain(stack@, j.journal@, *n0, *e0));
                    proof_assert!(chain(stack@, j.journal@, *n0, *e0));
                    proof_assert!(forall<i: Int> 0 <= i && i < *n0
                                  ==> j.journal@[i] == j0[i]);
                    k
                }
            }
            ProgE::Transfer(from, to, amt, k) => {
                if from >= state_len(j) || to >= state_len(j) || from == to {
                    Box::new(ProgE::Fail)
                } else if state_get(j, from) < amt {
                    Box::new(ProgE::Fail) // prod: balance check refuses
                } else if u64::MAX - state_get(j, to) < amt {
                    Box::new(ProgE::Fail) // supply-bound guard
                } else {
                    let jpre = snapshot!(j.journal@);
                    let spre = snapshot!(ints(j.state@));
                    let lpre = snapshot!(j.journal@.len());
                    let pc = snapshot!(if stack@.len() > 0
                        { stack@[stack@.len() - 1].c.journal_i@ } else { *n0 });
                    j.transfer(from, to, amt);
                    proof_assert!(undo_i(ints(j.state@), j.journal@, *lpre,
                                         j.journal@.len()) == *spre);
                    let _h7 = snapshot!(lemma_undo_split(ints(j.state@), j.journal@, *pc, *lpre,
                        j.journal@.len()));
                    let _h8 = snapshot!(lemma_undo_congr(*spre, *jpre, j.journal@,
                                                   *pc, *lpre));
                    proof_assert!(lemma_chain_congr(stack@, *jpre, j.journal@, *n0, *e0);
                                  true);
                    proof_assert!(chain(stack@, *jpre, *n0, *e0)
                                  ==> chain(stack@, j.journal@, *n0, *e0));
                    proof_assert!(chain(stack@, j.journal@, *n0, *e0));
                    proof_assert!(forall<i: Int> 0 <= i && i < *n0
                                  ==> j.journal@[i] == j0[i]);
                    k
                }
            }
            ProgE::Warm(slot, k) => {
                if slot >= state_len(j) || state_get(j, slot) != 0 {
                    Box::new(ProgE::Fail) // guard: propagate as failure
                } else {
                    let jpre = snapshot!(j.journal@);
                    let spre = snapshot!(ints(j.state@));
                    let lpre = snapshot!(j.journal@.len());
                    let pc = snapshot!(if stack@.len() > 0
                        { stack@[stack@.len() - 1].c.journal_i@ } else { *n0 });
                    j.warm(slot);
                    proof_assert!(undo_i(ints(j.state@), j.journal@, *lpre,
                                         j.journal@.len()) == *spre);
                    let _hx10 = snapshot!(lemma_undo_split(ints(j.state@), j.journal@, *pc, *lpre,
                        j.journal@.len()));
                    let _hy10 = snapshot!(lemma_undo_congr(*spre, *jpre, j.journal@,
                                                   *pc, *lpre));
                    proof_assert!(lemma_chain_congr(stack@, *jpre, j.journal@, *n0, *e0);
                                  true);
                    proof_assert!(chain(stack@, *jpre, *n0, *e0)
                                  ==> chain(stack@, j.journal@, *n0, *e0));
                    proof_assert!(chain(stack@, j.journal@, *n0, *e0));
                    proof_assert!(forall<i: Int> 0 <= i && i < *n0
                                  ==> j.journal@[i] == j0[i]);
                    k
                }
            }
            ProgE::Bump(slot, k) => {
                if slot >= state_len(j) || state_get(j, slot) == u64::MAX {
                    Box::new(ProgE::Fail) // guard: propagate as failure
                } else {
                    let jpre = snapshot!(j.journal@);
                    let spre = snapshot!(ints(j.state@));
                    let lpre = snapshot!(j.journal@.len());
                    let pc = snapshot!(if stack@.len() > 0
                        { stack@[stack@.len() - 1].c.journal_i@ } else { *n0 });
                    j.bump(slot);
                    proof_assert!(undo_i(ints(j.state@), j.journal@, *lpre,
                                         j.journal@.len()) == *spre);
                    let _hx11 = snapshot!(lemma_undo_split(ints(j.state@), j.journal@, *pc, *lpre,
                        j.journal@.len()));
                    let _hy11 = snapshot!(lemma_undo_congr(*spre, *jpre, j.journal@,
                                                   *pc, *lpre));
                    proof_assert!(lemma_chain_congr(stack@, *jpre, j.journal@, *n0, *e0);
                                  true);
                    proof_assert!(chain(stack@, *jpre, *n0, *e0)
                                  ==> chain(stack@, j.journal@, *n0, *e0));
                    proof_assert!(chain(stack@, j.journal@, *n0, *e0));
                    proof_assert!(forall<i: Int> 0 <= i && i < *n0
                                  ==> j.journal@[i] == j0[i]);
                    k
                }
            }
            ProgE::Frame(body, catch, k) => {
                let st0 = snapshot!(stack@);
                let entry = snapshot!(ints(j.state@));
                let pc0 = snapshot!(if stack@.len() > 0
                    { stack@[stack@.len() - 1].c.journal_i@ } else { *n0 });
                let pe0 = snapshot!(if stack@.len() > 0
                    { *stack@[stack@.len() - 1].entry } else { *e0 });
                // prod frame open (EVM half): indices + depth only.
                let c = j.checkpoint();
                stack.push(Level { k, catch, c, entry });
                // the old top segment becomes the new top link.
                proof_assert!(stack@.subsequence(0, stack@.len() - 1).ext_eq(*st0));
                proof_assert!(stack@.subsequence(0, stack@.len() - 1) == *st0);
                proof_assert!(stack@[stack@.len() - 1].c.journal_i@
                              == j.journal@.len());
                proof_assert!(*stack@[stack@.len() - 1].entry == ints(j.state@));
                proof_assert!(prev_c(stack@, *n0) == *pc0);
                proof_assert!(prev_e(stack@, *e0) == *pe0);
                proof_assert!(chain(stack@, j.journal@, *n0, *e0));
                proof_assert!(forall<i: Int> 0 <= i && i < *n0
                              ==> j.journal@[i] == j0[i]);
                body
            }
        };
        cur = next;
    }
    // Fuel exhausted: unwind every open frame by revert — the OOG
    // cascade (prod: the deepest error propagates as reverts).
    #[variant(stack@.len())]
    #[invariant(inv_e(*j))]
    #[invariant(j.state@.len() == e0.len())]
    #[invariant(j.depth@ == *d0 + stack@.len())]
    #[invariant(j.journal@.len() >= *n0)]
    #[invariant(forall<i: Int> 0 <= i && i < *n0 ==> j.journal@[i] == j0[i])]
    #[invariant(chain(stack@, j.journal@, *n0, *e0))]
    #[invariant(stack@.len() > 0
                ==> *n0 <= stack@[stack@.len() - 1].c.journal_i@
                    && stack@[stack@.len() - 1].c.journal_i@ <= j.journal@.len()
                    && undo_i(ints(j.state@), j.journal@,
                              stack@[stack@.len() - 1].c.journal_i@, j.journal@.len())
                       == *stack@[stack@.len() - 1].entry
                    && wf_i(ints(j.state@), j.journal@,
                            stack@[stack@.len() - 1].c.journal_i@, j.journal@.len()))]
    #[invariant(stack@.len() == 0
                ==> undo_i(ints(j.state@), j.journal@, *n0, j.journal@.len()) == *e0
                    && wf_i(ints(j.state@), j.journal@, *n0, j.journal@.len()))]
    while stack.len() > 0 {
        let st_pre = snapshot!(stack@);
        match stack.pop() {
            None => return OutE::Rev, // unreachable
            Some(level) => {
                let Level { k: _, catch: _, c, entry } = level;
                let ci = snapshot!(c.journal_i@);
                let le = snapshot!(*entry);
                let jpre = snapshot!(j.journal@);
                let pc = snapshot!(if stack@.len() > 0
                    { stack@[stack@.len() - 1].c.journal_i@ } else { *n0 });
                proof_assert!(stack@.ext_eq(
                    st_pre.subsequence(0, st_pre.len() - 1)));
                proof_assert!(prev_c(*st_pre, *n0) == *pc
                              && prev_e(*st_pre, *e0)
                                 == (if stack@.len() > 0
                                     { *stack@[stack@.len() - 1].entry }
                                     else { *e0 })
                              && *pc <= *ci);
                j.checkpoint_revert(c);
                proof_assert!(ints(j.state@) == *le);
                proof_assert!(j.journal@.len() == *ci);
                proof_assert!(chain(stack@, *jpre, *n0, *e0));
                proof_assert!(undo_i(*le, *jpre, *pc, *ci)
                              == (if stack@.len() > 0
                                  { *stack@[stack@.len() - 1].entry }
                                  else { *e0 }));
                let _h10 = snapshot!(lemma_undo_congr(*le, *jpre, j.journal@,
                                               *pc, *ci));
                proof_assert!(lemma_chain_congr(stack@, *jpre, j.journal@, *n0, *e0);
                                  true);
                    proof_assert!(chain(stack@, *jpre, *n0, *e0)
                                  ==> chain(stack@, j.journal@, *n0, *e0));
                proof_assert!(chain(stack@, j.journal@, *n0, *e0));
                proof_assert!(forall<i: Int> 0 <= i && i < *n0
                              ==> j.journal@[i] == j0[i]);
            }
        }
    }
    OutE::Rev
}

/// **A8*-EJ2 on prod's ITERATIVE shape** — same statement as
/// `theorem_a8_ej2_frame_revert`, with the dispatch driven by the
/// explicit frame-stack loop instead of recursion.
#[check(terminates)]
#[requires(inv_e(*j))]
#[requires(j.depth@ + fuel@ + 1 <= u64::MAX@)]
#[ensures(inv_e(^j))]
#[ensures(match result {
    OutE::Rev =>
        (^j).state@ == j.state@
        && (^j).journal@.len() == j.journal@.len()
        && (forall<i: Int> 0 <= i && i < j.journal@.len()
            ==> (^j).journal@[i] == j.journal@[i]),
    OutE::Ok => true,
})]
#[ensures((^j).depth == j.depth)]
pub fn theorem_a8_iter_frame_revert(j: &mut EvmJournal, body: Box<ProgE>, fuel: u64) -> OutE {
    let s0 = snapshot!(j.state@);
    let n0 = snapshot!(j.journal@.len());
    let c = j.checkpoint();
    let r = serve_iter(j, body, fuel);
    match r {
        OutE::Ok => {
            j.checkpoint_commit();
            OutE::Ok
        }
        OutE::Rev => {
            j.checkpoint_revert(c);
            proof_assert!(ints(j.state@) == ints(*s0));
            proof_assert!(lemma_ints_get(j.state@); true);
            proof_assert!(lemma_ints_get(*s0); true);
            proof_assert!(j.state@.ext_eq(*s0));
            OutE::Rev
        }
    }
}
