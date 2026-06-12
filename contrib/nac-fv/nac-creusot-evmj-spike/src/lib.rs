//! NAC A8* — revm `JournalInner`'s replay-undo discipline satisfies
//! IFACE-EJ (proving-session target: shrink A8* from "prod behaves like
//! the snapshot reference model" to recopy faithfulness).
//!
//! Recopy of revm-context 15.0.0 `src/journal/inner.rs:577-614`
//! (`checkpoint` = indices only, no state copy; `checkpoint_commit` =
//! depth decrement ONLY — journal entries stay; `checkpoint_revert` =
//! `journal.drain(checkpoint.journal_i..).rev().for_each(revert)`), plus
//! the had-value arms of `JournalEntry::revert` (revm-context-interface
//! 16.0.0 `src/journaled_state/entry.rs:310-415`: StorageChanged /
//! BalanceChange / NonceChange all restore a recorded previous value).
//! Audited patches (P-ledger in SPIKE-FINDINGS): `drain().rev()`
//! rewritten as a pop loop (same traversal order: last entry first);
//! the entry alphabet collapsed to the had-value shape; side queues
//! (logs, selfdestructed) and transient storage out of scope.
#![cfg_attr(not(creusot), allow(unused))]
#![recursion_limit = "512"]
use creusot_std::logic::{Int, Seq};
use creusot_std::prelude::*;

/// Had-value journal entry: enough to undo (prod records the previous
/// value at write time, `entry.rs:403-411` restores it).
pub struct Entry {
    pub slot: usize,
    pub had: u64,
}

/// The journaled state: a flat account/slot space (`EvmState` collapsed
/// to one indexed region), the entry journal, and revm's frame depth.
pub struct EvmJournal {
    pub state: Vec<u64>,
    pub journal: Vec<Entry>,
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
pub fn inv_e(j: EvmJournal) -> bool {
    pearlite! {
        forall<i: Int> 0 <= i && i < j.journal@.len()
            ==> j.journal@[i].slot@ < j.state@.len()
    }
}

/// Reverse replay of the journal range `[lo, hi)` over a state view —
/// the denotation of prod's `drain(..).rev().for_each(revert)`: the
/// LAST entry is undone first.
#[logic]
#[variant(hi - lo)]
pub fn undo_range(s: Seq<u64>, j: Seq<Entry>, lo: Int, hi: Int) -> Seq<u64> {
    pearlite! {
        if hi <= lo {
            s
        } else {
            undo_range(s.set(j[hi - 1].slot@, j[hi - 1].had), j, lo, hi - 1)
        }
    }
}

/// `undo_range` composes: undoing `[lo, hi)` = undoing `[mid, hi)` then
/// `[lo, mid)`. The algebra behind commit-keeps-entries: a committed
/// child's range is replayed as part of the parent's range.
#[logic]
#[variant(hi - mid)]
#[requires(lo <= mid && mid <= hi)]
#[ensures(undo_range(s, j, lo, hi) == undo_range(undo_range(s, j, mid, hi), j, lo, mid))]
pub fn lemma_undo_split(s: Seq<u64>, j: Seq<Entry>, lo: Int, mid: Int, hi: Int) {
    pearlite! {
        if hi <= mid {
        } else {
            lemma_undo_split(s.set(j[hi - 1].slot@, j[hi - 1].had), j, lo, mid, hi - 1)
        }
    }
}

/// `undo_range` reads only the entries in `[lo, hi)` — the congruence
/// that lets a child's restoration argument survive the parent's later
/// appends.
#[logic]
#[variant(hi - lo)]
#[requires(forall<i: Int> lo <= i && i < hi ==> j1[i] == j2[i])]
#[ensures(undo_range(s, j1, lo, hi) == undo_range(s, j2, lo, hi))]
pub fn lemma_undo_congr(s: Seq<u64>, j1: Seq<Entry>, j2: Seq<Entry>, lo: Int, hi: Int) {
    pearlite! {
        if hi <= lo {
        } else {
            lemma_undo_congr(s.set(j1[hi - 1].slot@, j1[hi - 1].had), j1, j2, lo, hi - 1)
        }
    }
}

/// The unwrite identity: writing `v` then restoring the recorded
/// previous value is a no-op — the algebra of one had-value undo step.
#[logic]
#[requires(0 <= k && k < s.len())]
#[ensures(s.set(k, v).set(k, s[k]).ext_eq(s))]
#[ensures(s.set(k, v).set(k, s[k]) == s)]
pub fn lemma_unwrite(s: Seq<u64>, k: Int, v: u64) {
    let _ = (s, k, v);
}

impl EvmJournal {
    /// The write shape shared by `set_storage`/balance/nonce updates:
    /// journal the previous value, then write (`inner.rs` `set_storage`,
    /// `touch_account` + change patterns).
    #[check(terminates)]
    #[requires(inv_e(*self))]
    #[requires(slot@ < self.state@.len())]
    #[ensures(inv_e(^self))]
    #[ensures((^self).state@ == self.state@.set(slot@, v))]
    #[ensures((^self).state@.len() == self.state@.len())]
    #[ensures((^self).journal@.len() == self.journal@.len() + 1)]
    #[ensures(forall<i: Int> 0 <= i && i < self.journal@.len()
              ==> (^self).journal@[i] == self.journal@[i])]
    #[ensures((^self).journal@[self.journal@.len()].slot@ == slot@
              && (^self).journal@[self.journal@.len()].had == self.state@[slot@])]
    #[ensures((^self).depth == self.depth)]
    pub fn write(&mut self, slot: usize, v: u64) {
        let had = self.state[slot];
        self.journal.push(Entry { slot, had });
        self.state[slot] = v;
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
    /// the committed frame's entries STAY in the journal. This is why
    /// an outer revert restores through a committed child (EJ-3's
    /// composition half holds structurally).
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
    /// contract states the denotation: the final state is exactly
    /// `undo_range` of the drained range. (prod's `drain(..).rev()`
    /// recopied as a pop loop — same traversal, audited.)
    #[check(terminates)]
    #[requires(inv_e(*self))]
    #[requires(c.journal_i@ <= self.journal@.len())]
    #[ensures(inv_e(^self))]
    #[ensures((^self).state@
              == undo_range(self.state@, self.journal@, c.journal_i@, self.journal@.len()))]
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
        #[invariant(undo_range(self.state@, *j0, c.journal_i@, self.journal@.len())
                    == undo_range(*s0, *j0, c.journal_i@, *n0))]
        while self.journal.len() > c.journal_i {
            let e = match self.journal.pop() {
                Some(e) => e,
                None => return, // unreachable: len > journal_i >= 0
            };
            proof_assert!(self.journal@
                .ext_eq(j0.subsequence(0, self.journal@.len())));
            // the popped entry IS the original journal's entry at the
            // new length — the identity the undo step folds over.
            proof_assert!(e.slot@ == j0[self.journal@.len()].slot@
                          && e.had == j0[self.journal@.len()].had);
            proof_assert!(e.slot@ < self.state@.len());
            let st = snapshot!(self.state@);
            self.state[e.slot] = e.had;
            // ext bridge: index-assign yields pointwise facts; undo_range
            // needs the literal `set` term.
            proof_assert!(self.state@.ext_eq(st.set(e.slot@, e.had)));
        }
        proof_assert!(self.journal@.ext_eq(j0.subsequence(0, c.journal_i@)));
    }
}

/// Frame-structured program over the journaled state — the op alphabet
/// the IFACE-EJ statements quantify over. `Frame(body, catch, k)` is
/// prod's call discipline: `checkpoint` / run body / `checkpoint_commit`
/// on success, `checkpoint_revert` on failure.
pub enum ProgE {
    Done,
    Fail,
    Write(usize, u64, Box<ProgE>),
    Frame(Box<ProgE>, bool, Box<ProgE>),
}

pub enum OutE {
    Ok,
    Rev,
}

/// The dispatch loop driving the recopied machinery. The KEY ensures is
/// the replay capital: the journal suffix this run appended, reverse-
/// replayed, restores the entry state — for ANY program. This is the
/// journal-replay analog of the Michelson twin's frame capital (I-1).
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
#[ensures(undo_range((^j).state@, (^j).journal@, j.journal@.len(), (^j).journal@.len())
          == j.state@)]
pub fn serve_e(j: &mut EvmJournal, p: &ProgE, fuel: u64) -> OutE {
    if fuel == 0 {
        return OutE::Rev;
    }
    match p {
        ProgE::Done => OutE::Ok,
        ProgE::Fail => OutE::Rev,
        ProgE::Write(slot, v, k) => {
            if *slot >= self_state_len(j) {
                return OutE::Rev; // model guard: out-of-space write refused
            }
            let s0 = snapshot!(j.state@);
            let n0 = snapshot!(j.journal@.len());
            j.write(*slot, *v);
            let r = serve_e(j, k, fuel - 1);
            proof_assert!(lemma_undo_split(
                j.state@, j.journal@, *n0, *n0 + 1, j.journal@.len()); true);
            proof_assert!(j.journal@[*n0].slot@ == slot@
                          && j.journal@[*n0].had == s0[slot@]);
            proof_assert!(lemma_unwrite(*s0, slot@, *v); true);
            proof_assert!(undo_range(j.state@, j.journal@, *n0, j.journal@.len())
                          == *s0);
            r
        }
        ProgE::Frame(body, catch, k) => {
            let s0 = snapshot!(j.state@);
            let n0 = snapshot!(j.journal@.len());
            // prod frame open (`journal.rs:320-324`, EVM half):
            let c = j.checkpoint();
            let r = serve_e(j, body, fuel - 1);
            let sb = snapshot!(j.state@);
            let jb = snapshot!(j.journal@);
            let n1 = snapshot!(j.journal@.len());
            match r {
                OutE::Ok => {
                    // prod frame close, success (`journal.rs:327-333`):
                    // entries STAY — only the depth moves.
                    j.checkpoint_commit();
                    let r2 = serve_e(j, k, fuel - 1);
                    // capital stitch: split at the body/k boundary, then
                    // the k-suffix restores sb, whose body-range replay
                    // (congruent: k preserved it) restores s0.
                    proof_assert!(lemma_undo_split(
                        j.state@, j.journal@, *n0, *n1, j.journal@.len()); true);
                    proof_assert!(lemma_undo_congr(
                        *sb, j.journal@, *jb, *n0, *n1); true);
                    proof_assert!(undo_range(j.state@, j.journal@, *n0, j.journal@.len())
                                  == *s0);
                    r2
                }
                OutE::Rev => {
                    // prod frame close, failure (`journal.rs:336-349`):
                    // drain-rev-undo back to the checkpoint. The body's
                    // replay capital IS the restoration.
                    j.checkpoint_revert(c);
                    proof_assert!(j.state@ == *s0);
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

/// Length accessor (model helper; keeps the guard expressible).
#[check(terminates)]
#[ensures(result@ == j.state@.len())]
pub fn self_state_len(j: &EvmJournal) -> usize {
    j.state.len()
}

/// **A8*-EJ2 on the REAL replay mechanism** — a failing frame, closed by
/// prod's `checkpoint_revert` drain, restores the WHOLE state exactly
/// (every slot, not a subtree) and leaves the journal at its entry
/// length — for ANY body program, any state, any fuel. The body may
/// contain arbitrarily nested committed and reverted frames: committed
/// children keep their entries in the journal (commit touches only the
/// depth), and the outer drain replays THROUGH them — the
/// revert-through-committed-child property, here structural.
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
            proof_assert!(j.state@ == *s0);
            OutE::Rev
        }
    }
}
