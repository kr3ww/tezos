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
