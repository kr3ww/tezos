//! NAC PM1 — the MIR interpreter's EXECUTION SHAPE carries the proven
//! journal-revert guarantee. The Michelson-side twin of the revm
//! `serve_iter` lift (`nac-creusot-evmj-spike`): the journal-revert
//! restoration result, transported onto the MICHELSON interpreter's
//! stack-machine shape — an iterative stepper over an instruction list
//! that drives a had-value journal through frame open / sub-list run /
//! commit-or-revert events.
//!
//! **What this proves (the SHAPE half of PM1's op-semantics residue).**
//! Model the MIR interpreter as a step loop over a `MirInstr` list
//! (prod: `run_interp_driver`'s `while let Some(frame) = frames.pop()`
//! loop over `InterpFrame::NextInstr { block, idx }`, walking an
//! instruction slice — `contrib/mir/src/interpreter.rs:827-895` at
//! `92c762837e`). A `Failwith` (or any failing instruction) inside a
//! frame, closed by the frame's revert, restores the durable Michelson
//! state EXACTLY (every slot) and leaves the journal at its entry
//! length — for ANY instruction list, any state, any fuel. This is the
//! MIR-side `theorem_a8_iter_frame_revert`.
//!
//! **What this does NOT prove (the named residue that stays open).**
//! We model the interpreter's FRAME / REVERT PLUMBING — what the
//! stepper does AROUND op effects (open a frame, run a sub-list,
//! commit or drain-revert). We do NOT model Michelson's actual opcode
//! DENOTATIONS: arithmetic, stack typing, the `IStack` discipline, gas
//! costs. The only op effect modeled is `Write(slot, val)` to the
//! durable state — the journalled-effect primitive. The claim is
//! precisely: the journal-revert guarantee survives transport onto the
//! stack-machine interpreter SHAPE. The remaining half — that each real
//! opcode's state effect is journalled with its had-value — stays a
//! named residue (PM1-DENOTE).
//!
//! **Prod grounding (file:line at commit `92c762837e`).**
//!  - Frame protocol: `etherlink/kernel_latest/tezosx-journal/src/
//!    michelson_journal.rs` — `checkpoint` (snapshot + record revert
//!    target), `commit_frame` (drop the frame's snapshots, keep state),
//!    `revert_frame` (restore durable storage from the watermark
//!    snapshot). Modeled here index-only (the snapshot-region machinery
//!    is proven verbatim in `nac-creusot-atom-spike/src/twin.rs`); this
//!    spike reuses the *shape* and proves the restoration ALGEBRA on a
//!    had-value journal, the way the EVM `JournalInner` half does.
//!  - Interpreter loop: `contrib/mir/src/interpreter.rs:827-895`
//!    (`run_done_until` + `run_interp_driver`) — a stack machine: an
//!    explicit `Vec<InterpFrame>` worklist popped in a `while let`
//!    loop, each `NextInstr` frame walking an instruction slice by
//!    index; control flow (`Open*` arms) pushes sub-block frames.
//!    Modeled as the `interp_iter` continuation/frame stack.
//!  - CRAC frame open/close around interpretation:
//!    `etherlink/kernel_latest/tezos_execution/src/lib.rs`
//!    `cross_runtime_transfer` (`checkpoint` at :1340-1344; the
//!    transfer runs, then commit on success / revert on failure) —
//!    the frame-around-interpretation shape, already modeled by the
//!    mirtrig/atom spikes; reused here.
//!
//! **Why the had-value (`set`) fold, not the `ints` lift.** The revm
//! spike needed `Seq<Int>` because `BalanceTransfer`'s undo is inverse
//! ARITHMETIC (needs `+`/`-` on slot values). Here the only op is a
//! had-value `Write`, whose undo is a pure `set` to the recorded prior
//! value — never out of u64 bounds. So the whole undo algebra lives at
//! `Vec<u64>`/`Seq<u64>` level with NO `ints` view and NO `wf_i`
//! bounds predicate. Simpler, and faithful: the Michelson durable
//! state restore IS a snapshot write-back (`store_move`), a had-value
//! restore, not arithmetic.
#![cfg_attr(not(creusot), allow(unused))]
#![recursion_limit = "512"]
use creusot_std::logic::{Int, Seq};
use creusot_std::prelude::*;

// ===========================================================================
// The durable state + had-value journal.
// ===========================================================================

/// A had-value journal entry: the slot written and its PRIOR value.
/// (Prod: the snapshot the frame `checkpoint` copies before the frame
/// runs — restored verbatim by `revert_frame`. Per-slot here because the
/// undo algebra is per-slot and the Michelson durable state restore is a
/// had-value write-back, not arithmetic.)
pub struct Had {
    pub slot: usize,
    pub had: u64,
}

/// The journalled durable Michelson state: a flat slot region and the
/// had-value journal. (Prod separates the snapshot region from the user
/// region by path prefixing; the snapshot machinery itself is proven in
/// the atom spike. Here the journal IS the reverse-replayable record.)
pub struct MirJournal {
    pub state: Vec<u64>,
    pub journal: Vec<Had>,
    pub depth: u64,
}

/// A caller-held checkpoint: the journal length at frame open (prod's
/// `snapshot_watermark` — the index the revert drains back to).
pub struct Ckpt {
    pub journal_i: usize,
}

/// Every journal entry indexes inside the state (write-time guarantee).
#[logic]
pub fn inv(j: MirJournal) -> bool {
    pearlite! {
        forall<i: Int> 0 <= i && i < j.journal@.len()
            ==> j.journal@[i].slot@ < j.state@.len()
    }
}

/// One undo step of a had-value entry: restore the recorded prior value.
/// A pure `set` — always in u64 bounds (no `ok1`/`wf_i` needed).
#[logic]
pub fn undo1(t: Seq<u64>, e: Had) -> Seq<u64> {
    pearlite! { t.set(e.slot@, e.had) }
}

/// Reverse replay of the journal range `[lo, hi)` — the denotation of
/// the frame revert's drain-back-to-watermark: the LAST entry first.
#[logic]
#[variant(hi - lo)]
pub fn undo_i(t: Seq<u64>, j: Seq<Had>, lo: Int, hi: Int) -> Seq<u64> {
    pearlite! {
        if hi <= lo {
            t
        } else {
            undo_i(undo1(t, j[hi - 1]), j, lo, hi - 1)
        }
    }
}

/// `undo_i` composes across a midpoint (the algebra behind
/// commit-keeps-entries: the parent drain replays THROUGH a committed
/// child's entries).
#[logic]
#[variant(hi - mid)]
#[requires(lo <= mid && mid <= hi)]
#[ensures(undo_i(t, j, lo, hi) == undo_i(undo_i(t, j, mid, hi), j, lo, mid))]
pub fn lemma_undo_split(t: Seq<u64>, j: Seq<Had>, lo: Int, mid: Int, hi: Int) {
    pearlite! {
        if hi <= mid {
        } else {
            lemma_undo_split(undo1(t, j[hi - 1]), j, lo, mid, hi - 1)
        }
    }
}

/// `undo_i` reads only the entries in `[lo, hi)` — a child's restoration
/// argument survives the parent's later appends (and truncations down to
/// the range).
#[logic]
#[variant(hi - lo)]
#[requires(forall<i: Int> lo <= i && i < hi ==> j1[i] == j2[i])]
#[ensures(undo_i(t, j1, lo, hi) == undo_i(t, j2, lo, hi))]
pub fn lemma_undo_congr(t: Seq<u64>, j1: Seq<Had>, j2: Seq<Had>, lo: Int, hi: Int) {
    pearlite! {
        if hi <= lo {
        } else {
            lemma_undo_congr(undo1(t, j1[hi - 1]), j1, j2, lo, hi - 1)
        }
    }
}

impl MirJournal {
    /// A journalled durable write (prod: a Michelson state effect under
    /// the snapshot): record the prior value, then write. The replay
    /// capital of one step: reverse-replaying the appended entry restores
    /// the pre-write state exactly.
    #[check(terminates)]
    #[requires(inv(*self))]
    #[requires(slot@ < self.state@.len())]
    #[ensures(inv(^self))]
    #[ensures((^self).state@ == self.state@.set(slot@, v))]
    #[ensures((^self).state@.len() == self.state@.len())]
    #[ensures((^self).journal@.len() == self.journal@.len() + 1)]
    #[ensures(forall<i: Int> 0 <= i && i < self.journal@.len()
              ==> (^self).journal@[i] == self.journal@[i])]
    #[ensures(undo1((^self).state@, (^self).journal@[self.journal@.len()])
              == self.state@)]
    #[ensures((^self).depth == self.depth)]
    pub fn write(&mut self, slot: usize, v: u64) {
        let s0 = snapshot!(self.state@);
        let had = self.state[slot];
        self.journal.push(Had { slot, had });
        self.state[slot] = v;
        proof_assert!(self.state@.ext_eq(s0.set(slot@, v)));
        proof_assert!(s0.set(slot@, v).set(slot@, s0[slot@]).ext_eq(*s0));
    }

    /// `checkpoint` (prod `michelson_journal.rs`: snapshot the subtree,
    /// record the revert target / watermark, bump depth — no state
    /// mutation). Caller-held by value here; the snapshot copy is the
    /// atom spike's proven machinery.
    #[check(terminates)]
    #[requires(inv(*self))]
    #[requires(self.depth@ < u64::MAX@)]
    #[ensures(inv(^self))]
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

    /// `commit_frame` (prod: drop the frame's snapshots, keep durable
    /// state and the journalled effects). Depth decrement ONLY — the
    /// committed frame's entries STAY, and the parent drain replays
    /// through them.
    #[check(terminates)]
    #[requires(inv(*self))]
    #[ensures(inv(^self))]
    #[ensures((^self).state@ == self.state@)]
    #[ensures((^self).journal@ == self.journal@)]
    #[ensures((^self).depth@ == if self.depth@ == 0 { 0 } else { self.depth@ - 1 })]
    pub fn commit_frame(&mut self) {
        self.depth = self.depth.saturating_sub(1);
    }

    /// `revert_frame` (prod: restore durable storage from the watermark
    /// snapshot). Truncate the journal to the checkpoint and undo the
    /// drained entries in REVERSE order — the denotation `undo_i`. The
    /// restore is a had-value write-back per entry (a pure `set`); no
    /// bounds obligation (unlike the EVM transfer's inverse arithmetic).
    #[check(terminates)]
    #[requires(inv(*self))]
    #[requires(c.journal_i@ <= self.journal@.len())]
    #[ensures(inv(^self))]
    #[ensures((^self).state@
              == undo_i(self.state@, self.journal@, c.journal_i@, self.journal@.len()))]
    #[ensures((^self).state@.len() == self.state@.len())]
    #[ensures((^self).journal@ == self.journal@.subsequence(0, c.journal_i@))]
    #[ensures((^self).depth@ == if self.depth@ == 0 { 0 } else { self.depth@ - 1 })]
    pub fn revert_frame(&mut self, c: Ckpt) {
        self.depth = self.depth.saturating_sub(1);
        let s0 = snapshot!(self.state@);
        let j0 = snapshot!(self.journal@);
        let n0 = snapshot!(self.journal@.len());
        #[variant(self.journal@.len() - c.journal_i@)]
        #[invariant(c.journal_i@ <= self.journal@.len() && self.journal@.len() <= *n0)]
        #[invariant(self.journal@ == j0.subsequence(0, self.journal@.len()))]
        #[invariant(self.state@.len() == s0.len())]
        #[invariant(undo_i(self.state@, *j0, c.journal_i@, self.journal@.len())
                    == undo_i(*s0, *j0, c.journal_i@, *n0))]
        while self.journal.len() > c.journal_i {
            let e = match self.journal.pop() {
                Some(e) => e,
                None => return, // unreachable: len > journal_i >= 0
            };
            proof_assert!(self.journal@
                .ext_eq(j0.subsequence(0, self.journal@.len())));
            // the popped entry IS the original journal's entry at the new
            // length — the identity the undo step folds over.
            proof_assert!(e == j0[self.journal@.len()]);
            let st = snapshot!(self.state@);
            self.state[e.slot] = e.had;
            proof_assert!(self.state@.ext_eq(st.set(e.slot@, e.had)));
            proof_assert!(self.state@ == undo1(*st, j0[self.journal@.len()]));
        }
        proof_assert!(self.journal@.ext_eq(j0.subsequence(0, c.journal_i@)));
    }
}

// ===========================================================================
// The MIR instruction alphabet + the recursive interpreter (warm-up).
// ===========================================================================

/// The modeled MIR instruction alphabet. A `MirInstr` LIST is the
/// instruction block the interpreter walks (prod: `&[Instruction<'a>]`).
///  - `Write(slot, val)` — a journalled durable state effect (the only
///    op DENOTATION modeled; the residue PM1-DENOTE is "every real
///    opcode effect is a `Write`").
///  - `Crossing(body, catch)` — open a frame, run the sub-list `body`,
///    commit on success / revert on failure (prod: a CRAC cross-runtime
///    call, `cross_runtime_transfer`, or any `Open*` sub-block whose
///    failure triggers `revert_frame`). `catch == true` swallows the
///    sub-list's failure (continue the parent list); `false` propagates.
///  - `Failwith` — the `FAILWITH` opcode: fail the current list.
pub enum MirInstr {
    Write(usize, u64),
    Crossing(Box<MirProg>, bool),
    Failwith,
}

/// An instruction list (prod: a Michelson code block / instruction
/// slice). Modeled as a cons-list so logic recursion has a `.len()`
/// variant; the iterative stepper walks it by index, like prod's
/// `NextInstr { block, idx }`.
pub enum MirProg {
    Nil,
    Cons(MirInstr, Box<MirProg>),
}

/// Interpreter outcome.
pub enum Out {
    Ok,
    Fail,
}

/// State-space accessor (keep the model's bad-slot guard expressible).
#[check(terminates)]
#[ensures(result@ == j.state@.len())]
pub fn state_len(j: &MirJournal) -> usize {
    j.state.len()
}

/// **The recursive MIR-shape lift (warm-up).** A direct-recursion
/// interpreter over the instruction list, frame-structured by
/// `Crossing`. Carries the **replay capital**: the journal suffix this
/// run appended, reverse-replayed, restores the entry state — for ANY
/// instruction list, any state, any fuel. (The iterative `interp_iter`
/// below proves the SAME on prod's explicit-stack shape.)
#[check(terminates)]
#[variant(fuel@)]
#[requires(inv(*j))]
#[requires(j.depth@ + fuel@ <= u64::MAX@)]
#[ensures(inv(^j))]
#[ensures((^j).state@.len() == j.state@.len())]
#[ensures((^j).depth == j.depth)]
#[ensures((^j).journal@.len() >= j.journal@.len())]
#[ensures(forall<i: Int> 0 <= i && i < j.journal@.len()
          ==> (^j).journal@[i] == j.journal@[i])]
#[ensures(undo_i((^j).state@, (^j).journal@, j.journal@.len(), (^j).journal@.len())
          == j.state@)]
pub fn interp(j: &mut MirJournal, p: &MirProg, fuel: u64) -> Out {
    if fuel == 0 {
        return Out::Fail;
    }
    match p {
        MirProg::Nil => Out::Ok,
        MirProg::Cons(instr, rest) => match instr {
            MirInstr::Failwith => Out::Fail,
            MirInstr::Write(slot, v) => {
                if *slot >= state_len(j) {
                    return Out::Fail; // guard: bad slot fails the list
                }
                let n0 = snapshot!(j.journal@.len());
                j.write(*slot, *v);
                let sw = snapshot!(j.state@);
                let e1 = snapshot!(j.journal@[*n0]);
                let r = interp(j, rest, fuel - 1);
                proof_assert!(lemma_undo_split(
                    j.state@, j.journal@, *n0, *n0 + 1, j.journal@.len()); true);
                proof_assert!(j.journal@[*n0] == *e1);
                proof_assert!(undo_i(j.state@, j.journal@, *n0 + 1, j.journal@.len())
                              == *sw);
                r
            }
            MirInstr::Crossing(body, catch) => {
                let n0 = snapshot!(j.journal@.len());
                let s0 = snapshot!(j.state@);
                let c = j.checkpoint();
                let r = interp(j, body, fuel - 1);
                let sb = snapshot!(j.state@);
                let jb = snapshot!(j.journal@);
                let n1 = snapshot!(j.journal@.len());
                match r {
                    Out::Ok => {
                        // commit: entries stay; the parent drain replays
                        // through the committed child's entries.
                        j.commit_frame();
                        let r2 = interp(j, rest, fuel - 1);
                        proof_assert!(lemma_undo_split(
                            j.state@, j.journal@, *n0, *n1, j.journal@.len()); true);
                        proof_assert!(lemma_undo_congr(
                            *sb, j.journal@, *jb, *n0, *n1); true);
                        proof_assert!(undo_i(j.state@, j.journal@, *n0, j.journal@.len())
                                      == *s0);
                        r2
                    }
                    Out::Fail => {
                        // revert: drain-back-to-watermark restores the
                        // entry state; the body's capital IS the restore.
                        j.revert_frame(c);
                        proof_assert!(j.state@ == *s0);
                        proof_assert!(j.journal@.len() == *n0);
                        proof_assert!(forall<i: Int> 0 <= i && i < *n0
                                      ==> j.journal@[i] == jb[i]);
                        if *catch {
                            interp(j, rest, fuel - 1)
                        } else {
                            Out::Fail
                        }
                    }
                }
            }
        },
    }
}

/// **PM1 shape lift, recursive form** — a failing `Crossing` (a
/// `Failwith` or bad-slot inside the sub-list), closed by `revert_frame`,
/// restores the WHOLE durable state exactly (every slot) and leaves the
/// journal at its entry length, for ANY body list, any state, any fuel.
/// The MIR-side analog of the revm `theorem_a8_ej2_frame_revert`.
#[check(terminates)]
#[requires(inv(*j))]
#[requires(j.depth@ + fuel@ + 1 <= u64::MAX@)]
#[ensures(inv(^j))]
#[ensures(match result {
    Out::Fail =>
        (^j).state@ == j.state@
        && (^j).journal@.len() == j.journal@.len()
        && (forall<i: Int> 0 <= i && i < j.journal@.len()
            ==> (^j).journal@[i] == j.journal@[i]),
    Out::Ok => true,
})]
#[ensures((^j).depth == j.depth)]
pub fn theorem_pm1_rec_frame_revert(j: &mut MirJournal, body: &MirProg, fuel: u64) -> Out {
    let s0 = snapshot!(j.state@);
    let c = j.checkpoint();
    let r = interp(j, body, fuel);
    match r {
        Out::Ok => {
            j.commit_frame();
            Out::Ok
        }
        Out::Fail => {
            j.revert_frame(c);
            proof_assert!(j.state@ == *s0);
            proof_assert!(j.state@.ext_eq(*s0));
            Out::Fail
        }
    }
}

// ===========================================================================
// PM1 main result — the ITERATIVE interpreter over an explicit frame
// stack. Prod's `run_interp_driver` is a stack machine
// (`while let Some(frame) = frames.pop()`), NOT recursion; this is the
// faithful shape. `interp_iter` drives the SAME journal with that loop
// shape and carries the same replay capital.
// ===========================================================================

/// One open frame on the interpreter stack: the continuation list to run
/// at close (prod: the parent `NextInstr` frame resumed after a sub-block
/// completes), the catch flag, the caller-held checkpoint, and the GHOST
/// entry state (zero-sized at runtime — the proof's capital anchor).
pub struct Level {
    pub k: Box<MirProg>,
    pub catch: bool,
    pub c: Ckpt,
    pub entry: Snapshot<Seq<u64>>,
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
pub fn prev_e(s: Seq<Level>, e0: Seq<u64>) -> Seq<u64> {
    pearlite! {
        if s.len() <= 1 { e0 } else { *s[s.len() - 2].entry }
    }
}

/// The stack-indexed capital chain, RECURSIVE from the top: each level's
/// journal segment reverse-replays its entry state into the level below
/// (down to the run's entry state `e0` at `base`). Push/pop are one
/// definitional unfold each.
#[logic]
#[variant(s.len())]
pub fn chain(s: Seq<Level>, j: Seq<Had>, base: Int, e0: Seq<u64>) -> bool {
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
    j1: Seq<Had>,
    j2: Seq<Had>,
    base: Int,
    e0: Seq<u64>,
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

/// **PM1 shape lift, iterative form** — the replay capital carried by
/// prod's INTERPRETER SHAPE: an iterative step loop over an explicit
/// frame stack (push on `Crossing`, pop on list-end / `Failwith`, fuel
/// exhaustion unwinds every open frame by revert — the OOG cascade,
/// prod's `InterpretError::OutOfGas` propagating up the frame stack).
/// Same contract as the recursive `interp`. Guards propagate as a
/// `Failwith` step, never an early return (an early `Fail` return would
/// skip the unwind and leave the state unrestored).
#[check(terminates)]
#[requires(inv(*j))]
#[requires(j.depth@ + fuel@ <= u64::MAX@)]
#[ensures(inv(^j))]
#[ensures((^j).state@.len() == j.state@.len())]
#[ensures((^j).depth == j.depth)]
#[ensures((^j).journal@.len() >= j.journal@.len())]
#[ensures(forall<i: Int> 0 <= i && i < j.journal@.len()
          ==> (^j).journal@[i] == j.journal@[i])]
#[ensures(undo_i((^j).state@, (^j).journal@, j.journal@.len(), (^j).journal@.len())
          == j.state@)]
pub fn interp_iter(j: &mut MirJournal, p0: Box<MirProg>, fuel: u64) -> Out {
    let n0 = snapshot!(j.journal@.len());
    let e0 = snapshot!(j.state@);
    let j0 = snapshot!(j.journal@);
    let d0 = snapshot!(j.depth@);
    let mut cur: Box<MirProg> = p0;
    let mut stack: Vec<Level> = Vec::new();
    let mut steps: u64 = fuel;
    #[variant(steps@)]
    #[invariant(inv(*j))]
    #[invariant(j.state@.len() == e0.len())]
    #[invariant(j.depth@ == *d0 + stack@.len())]
    #[invariant(j.depth@ + steps@ <= u64::MAX@)]
    #[invariant(j.journal@.len() >= *n0)]
    #[invariant(forall<i: Int> 0 <= i && i < *n0 ==> j.journal@[i] == j0[i])]
    #[invariant(chain(stack@, j.journal@, *n0, *e0))]
    #[invariant(stack@.len() > 0
                ==> *n0 <= stack@[stack@.len() - 1].c.journal_i@
                    && stack@[stack@.len() - 1].c.journal_i@ <= j.journal@.len()
                    && undo_i(j.state@, j.journal@,
                              stack@[stack@.len() - 1].c.journal_i@, j.journal@.len())
                       == *stack@[stack@.len() - 1].entry)]
    #[invariant(stack@.len() == 0
                ==> undo_i(j.state@, j.journal@, *n0, j.journal@.len()) == *e0)]
    while steps > 0 {
        steps = steps - 1;
        let st_pre = snapshot!(stack@);
        let next: Box<MirProg> = match *cur {
            MirProg::Nil => match stack.pop() {
                None => return Out::Ok,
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
                    // commit: entries stay; the closed segment composes
                    // into the one below.
                    j.commit_frame();
                    proof_assert!(undo_i(j.state@, j.journal@, *ci,
                                         j.journal@.len()) == *le);
                    let _h1 = snapshot!(lemma_undo_split(j.state@, j.journal@, *pc, *ci,
                        j.journal@.len()));
                    proof_assert!(chain(stack@, j.journal@, *n0, *e0));
                    proof_assert!(forall<i: Int> 0 <= i && i < *n0
                                  ==> j.journal@[i] == j0[i]);
                    k
                }
            },
            MirProg::Cons(instr, rest) => match instr {
                MirInstr::Failwith => match stack.pop() {
                    None => return Out::Fail,
                    Some(level) => {
                        let Level { k, catch, c, entry } = level;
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
                        // revert: drain-back-to-watermark; the top
                        // segment's capital IS the restoration.
                        j.revert_frame(c);
                        proof_assert!(j.state@ == *le);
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
                        if catch { k } else { fail_prog() }
                    }
                },
                MirInstr::Write(slot, v) => {
                    if slot >= state_len(j) {
                        fail_prog() // guard: propagate as a Failwith list
                    } else {
                        let jpre = snapshot!(j.journal@);
                        let spre = snapshot!(j.state@);
                        let lpre = snapshot!(j.journal@.len());
                        let pc = snapshot!(if stack@.len() > 0
                            { stack@[stack@.len() - 1].c.journal_i@ } else { *n0 });
                        j.write(slot, v);
                        proof_assert!(undo_i(j.state@, j.journal@, *lpre,
                                             j.journal@.len()) == *spre);
                        let _h4 = snapshot!(lemma_undo_split(j.state@, j.journal@, *pc, *lpre,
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
                        rest
                    }
                }
                MirInstr::Crossing(body, catch) => {
                    let st0 = snapshot!(stack@);
                    let entry = snapshot!(j.state@);
                    let pc0 = snapshot!(if stack@.len() > 0
                        { stack@[stack@.len() - 1].c.journal_i@ } else { *n0 });
                    let pe0 = snapshot!(if stack@.len() > 0
                        { *stack@[stack@.len() - 1].entry } else { *e0 });
                    // frame open: indices + depth only.
                    let c = j.checkpoint();
                    stack.push(Level {
                        k: rest,
                        catch,
                        c,
                        entry,
                    });
                    // the old top segment becomes the new top link.
                    proof_assert!(stack@.subsequence(0, stack@.len() - 1).ext_eq(*st0));
                    proof_assert!(stack@.subsequence(0, stack@.len() - 1) == *st0);
                    proof_assert!(stack@[stack@.len() - 1].c.journal_i@
                                  == j.journal@.len());
                    proof_assert!(*stack@[stack@.len() - 1].entry == j.state@);
                    proof_assert!(prev_c(stack@, *n0) == *pc0);
                    proof_assert!(prev_e(stack@, *e0) == *pe0);
                    proof_assert!(chain(stack@, j.journal@, *n0, *e0));
                    proof_assert!(forall<i: Int> 0 <= i && i < *n0
                                  ==> j.journal@[i] == j0[i]);
                    body
                }
            },
        };
        cur = next;
    }
    // Fuel exhausted: unwind every open frame by revert — the OOG
    // cascade (prod: `OutOfGas` propagates up the frame stack, each
    // open frame reverting).
    #[variant(stack@.len())]
    #[invariant(inv(*j))]
    #[invariant(j.state@.len() == e0.len())]
    #[invariant(j.depth@ == *d0 + stack@.len())]
    #[invariant(j.journal@.len() >= *n0)]
    #[invariant(forall<i: Int> 0 <= i && i < *n0 ==> j.journal@[i] == j0[i])]
    #[invariant(chain(stack@, j.journal@, *n0, *e0))]
    #[invariant(stack@.len() > 0
                ==> *n0 <= stack@[stack@.len() - 1].c.journal_i@
                    && stack@[stack@.len() - 1].c.journal_i@ <= j.journal@.len()
                    && undo_i(j.state@, j.journal@,
                              stack@[stack@.len() - 1].c.journal_i@, j.journal@.len())
                       == *stack@[stack@.len() - 1].entry)]
    #[invariant(stack@.len() == 0
                ==> undo_i(j.state@, j.journal@, *n0, j.journal@.len()) == *e0)]
    while stack.len() > 0 {
        let st_pre = snapshot!(stack@);
        match stack.pop() {
            None => return Out::Fail, // unreachable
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
                j.revert_frame(c);
                proof_assert!(j.state@ == *le);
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
    Out::Fail
}

/// A standalone `Failwith`-only list (the failure continuation after a
/// caught/uncaught failure).
#[check(terminates)]
#[ensures(true)]
pub fn fail_prog() -> Box<MirProg> {
    Box::new(MirProg::Cons(MirInstr::Failwith, Box::new(MirProg::Nil)))
}

/// **PM1 main theorem — the MIR-side `theorem_a8_iter_frame_revert`.**
/// A failing `Crossing` (a `Failwith` or bad-slot anywhere inside the
/// sub-list, at any nesting), closed by `revert_frame`, restores the
/// WHOLE durable state exactly (every slot) and leaves the journal at
/// its entry length — with the dispatch driven by the EXPLICIT FRAME
/// STACK loop (prod's `run_interp_driver` shape), not recursion. For
/// ANY instruction list, any state, any fuel.
#[check(terminates)]
#[requires(inv(*j))]
#[requires(j.depth@ + fuel@ + 1 <= u64::MAX@)]
#[ensures(inv(^j))]
#[ensures(match result {
    Out::Fail =>
        (^j).state@ == j.state@
        && (^j).journal@.len() == j.journal@.len()
        && (forall<i: Int> 0 <= i && i < j.journal@.len()
            ==> (^j).journal@[i] == j.journal@[i]),
    Out::Ok => true,
})]
#[ensures((^j).depth == j.depth)]
pub fn theorem_pm1_iter_frame_revert(j: &mut MirJournal, body: Box<MirProg>, fuel: u64) -> Out {
    let s0 = snapshot!(j.state@);
    let c = j.checkpoint();
    let r = interp_iter(j, body, fuel);
    match r {
        Out::Ok => {
            j.commit_frame();
            Out::Ok
        }
        Out::Fail => {
            j.revert_frame(c);
            proof_assert!(j.state@ == *s0);
            proof_assert!(j.state@.ext_eq(*s0));
            Out::Fail
        }
    }
}
