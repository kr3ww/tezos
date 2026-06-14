#![recursion_limit = "512"]
//! M3 atom spike — step S1: the IFACE-EJ **reference implementation**.
//!
//! The M3 design (spec § 6 Log, 2026-06-11) axiomatizes the EVM journal
//! half as a six-clause interface (IFACE-EJ) and registers the planned
//! assumption A8* = "prod's `JournaledState` + the tezosx
//! `checkpoint_revert` glue satisfy the clauses". This spike provides the
//! **proven reference implementation** those clauses are stated against —
//! a snapshot stack over a toy EVM state — so A8* has the same shape and
//! epistemic weight as A1 (the host-store reference): "the real pair
//! behaves like this proven model".
//!
//! Proven here: EJ-1 (checkpoint captures the view, mutates nothing),
//! EJ-2 (revert restores the captured view exactly; LIFO token
//! discipline; older tokens stay live), EJ-3 (commit keeps the view and
//! preserves every OLDER live token's captured view — the clause that
//! makes an outer revert through committed children sound), plus the two
//! composition theorems used by ATOM-1/ATOM-2's lift:
//! `theorem_ej_revert_restores` and `theorem_ej_commit_composes`
//! (revert THROUGH a committed child).
#![cfg_attr(not(creusot), allow(unused))]
use creusot_std::logic::Seq;
use creusot_std::prelude::*;

pub mod twin;

/// Contractual copy of a state vector (no derives — spike convention).
#[check(terminates)]
#[ensures(result@ == v@)]
pub fn copy_state(v: &Vec<u64>) -> Vec<u64> {
    let mut out: Vec<u64> = Vec::new();
    let mut i: usize = 0;
    #[invariant(i@ <= v@.len())]
    #[invariant(out@.len() == i@)]
    #[invariant(forall<j: Int> 0 <= j && j < i@ ==> out@[j] == v@[j])]
    #[variant(v@.len() - i@)]
    while i < v.len() {
        out.push(v[i]);
        i += 1;
    }
    proof_assert!(out@.ext_eq(v@));
    out
}

/// The IFACE-EJ reference: a LIFO snapshot stack over a toy EVM state.
/// `view(self) = state@`; a checkpoint token is the stack index it was
/// pushed at; `view_at(self, cp) = stack@[cp]@`; `live(cp) = cp < |stack|`.
pub struct EvmJournalModel {
    pub state: Vec<u64>,
    pub stack: Vec<Vec<u64>>,
}

/// EJ-1 — checkpoint captures the current view and mutates nothing:
/// the returned token is live and its captured view equals the view now.
#[check(terminates)]
#[ensures((^ej).state@ == (*ej).state@)]
#[ensures(result@ == (*ej).stack@.len())]
#[ensures((^ej).stack@.len() == (*ej).stack@.len() + 1)]
#[ensures((^ej).stack@[result@]@ == (*ej).state@)]
#[ensures(forall<c: Int> 0 <= c && c < (*ej).stack@.len()
          ==> (^ej).stack@[c] == (*ej).stack@[c])]
pub fn checkpoint(ej: &mut EvmJournalModel) -> usize {
    let cp = ej.stack.len();
    let snap = copy_state(&ej.state);
    ej.stack.push(snap);
    cp
}

/// EJ-2 — revert restores the token's captured view exactly; the token
/// and every younger one are invalidated (LIFO), every older token stays
/// live with its captured view untouched.
#[check(terminates)]
#[requires(cp@ < (*ej).stack@.len())]
#[ensures((^ej).state@ == (*ej).stack@[cp@]@)]
#[ensures((^ej).stack@.len() == cp@)]
#[ensures(forall<c: Int> 0 <= c && c < cp@
          ==> (^ej).stack@[c] == (*ej).stack@[c])]
pub fn revert(ej: &mut EvmJournalModel, cp: usize) {
    let orig = snapshot!(ej.stack@);
    let restored = copy_state(&ej.stack[cp]);
    ej.state = restored;
    #[invariant(cp@ <= ej.stack@.len())]
    #[invariant(ej.stack@.len() <= orig.len())]
    #[invariant(forall<c: Int> 0 <= c && c < ej.stack@.len()
                ==> ej.stack@[c] == orig[c])]
    #[invariant(ej.state@ == orig[cp@]@)]
    #[variant(ej.stack@.len())]
    while ej.stack.len() > cp {
        ej.stack.pop();
    }
}

/// EJ-3 — commit keeps the view; committing the YOUNGEST live token (the
/// LIFO discipline prod's revm follows) pops it while every older token's
/// captured view survives — the parent's revert capability is funded.
#[check(terminates)]
#[requires(cp@ == (*ej).stack@.len() - 1)]
#[ensures((^ej).state@ == (*ej).state@)]
#[ensures((^ej).stack@.len() == cp@)]
#[ensures(forall<c: Int> 0 <= c && c < cp@
          ==> (^ej).stack@[c] == (*ej).stack@[c])]
pub fn commit(ej: &mut EvmJournalModel, cp: usize) {
    let _ = cp;
    ej.stack.pop();
}

/// A toy EVM effect (the write alphabet of the M3 design's `EvmOp::Write`).
#[check(terminates)]
#[ensures((^ej).state@ == (*ej).state@.push_back(x))]
#[ensures((^ej).stack@ == (*ej).stack@)]
pub fn write(ej: &mut EvmJournalModel, x: u64) {
    ej.state.push(x);
}

/// **Round-trip**: checkpoint; write; revert ⟹ the view is restored
/// byte-for-byte (EJ-1 + EJ-2 composed).
#[check(terminates)]
#[ensures((^ej).state@ == (*ej).state@)]
#[ensures((^ej).stack@.len() == (*ej).stack@.len())]
pub fn theorem_ej_revert_restores(ej: &mut EvmJournalModel, x: u64) {
    let snap = snapshot!(ej.state@);
    let cp = checkpoint(ej);
    write(ej, x);
    revert(ej, cp);
    proof_assert!(ej.state@ == *snap);
}

/// **Compose — revert through a committed child** (the ATOM-2-critical
/// case): outer checkpoint; write; inner checkpoint; write; commit the
/// inner; revert the outer ⟹ the view is the OUTER capture exactly —
/// an inner commit does not destroy the parent's revert capability.
#[check(terminates)]
#[ensures((^ej).state@ == (*ej).state@)]
#[ensures((^ej).stack@.len() == (*ej).stack@.len())]
pub fn theorem_ej_commit_composes(ej: &mut EvmJournalModel, x: u64, y: u64) {
    let snap = snapshot!(ej.state@);
    let outer = checkpoint(ej);
    write(ej, x);
    let inner = checkpoint(ej);
    write(ej, y);
    commit(ej, inner);
    revert(ej, outer);
    proof_assert!(ej.state@ == *snap);
}

// ===========================================================================
// S0 — the dispatch loop. Creusot constraints shaped this (ledger PM-S0):
// no recursion under Vec (programs are Box cons-trees) and no mutual
// recursion (ONE self-recursive `serve`; the runtime side is encoded in
// the op alphabet, not in types); fuel is debited at every step (a gas-
// like budget subsuming the depth cap). BOTH sides use the proven EJ
// reference model; the M2 journal twin swap is step S0b.
// ===========================================================================

/// Σ of a balance vector (wei/mutez-opaque single unit — delta PM-A3:
/// the cross-precision leg composes via the proven NAC-VAL-3 floor).
#[logic]
#[variant(s.len())]
pub fn sum(s: Seq<u64>) -> Int {
    pearlite! {
        if s.len() == 0 { 0 } else { s[0]@ + sum(s.subsequence(1, s.len())) }
    }
}

/// Σ under a single index write: sum(s[i := v]) = sum(s) − s[i] + v.
#[logic]
#[variant(s.len())]
#[requires(0 <= i && i < s.len())]
#[ensures(sum(s.set(i, v)) == sum(s) - s[i]@ + v@)]
pub fn lemma_sum_set(s: Seq<u64>, i: Int, v: u64) {
    if i > 0 {
        proof_assert!(s.set(i, v).subsequence(1, s.len())
                      .ext_eq(s.subsequence(1, s.len()).set(i - 1, v)));
        lemma_sum_set(s.subsequence(1, s.len()), i - 1, v);
    } else {
        proof_assert!(s.set(0, v).subsequence(1, s.len())
                      .ext_eq(s.subsequence(1, s.len())));
    }
}

/// A guarded balance transfer on the ledger journal's state: moves `amt`
/// from `from` to `to` if funded and no overflow — else **no mutation**
/// and `false` (the catchable-failure shape). Σ is conserved either way.
#[check(terminates)]
#[requires(from@ < (*led).state@.len())]
#[requires(to@ < (*led).state@.len())]
#[requires(from@ != to@)]
#[ensures((^led).stack@ == (*led).stack@)]
#[ensures((^led).state@.len() == (*led).state@.len())]
#[ensures(sum((^led).state@) == sum((*led).state@))]
#[ensures(result == false ==> (^led).state@ == (*led).state@)]
// Success-path FUNCTIONAL correctness, on the SAME journaled model as the safety
// + conservation theorems (the body already establishes the set-structure via the
// `ext_eq` asserts; this just exposes it in the contract): on success the transfer
// moves EXACTLY the intended balance — `from` debited, `to` credited, all else
// unchanged. So `Outcome::Applied` is no longer merely Σ-conserving here.
#[ensures(result ==> (^led).state@[from@]@ == (*led).state@[from@]@ - amt@)]
#[ensures(result ==> (^led).state@[to@]@ == (*led).state@[to@]@ + amt@)]
#[ensures(result ==> forall<i: Int> 0 <= i && i < (*led).state@.len()
          && i != from@ && i != to@ ==> (^led).state@[i] == (*led).state@[i])]
pub fn ledger_transfer(led: &mut EvmJournalModel, from: usize, to: usize, amt: u64) -> bool {
    let a = led.state[from];
    let b = led.state[to];
    if a < amt || b > u64::MAX - amt {
        return false; // underfunded or cap: catchable, zero mutation
    }
    let s0 = snapshot!(led.state@);
    led.state[from] = a - amt;
    proof_assert!(led.state@.ext_eq(s0.set(from@, (a - amt))));
    proof_assert!(lemma_sum_set(*s0, from@, a - amt); true);
    let s1 = snapshot!(led.state@);
    led.state[to] = b + amt;
    proof_assert!(led.state@.ext_eq(s1.set(to@, (b + amt))));
    proof_assert!(lemma_sum_set(*s1, to@, b + amt); true);
    true
}

/// Fee-carrying transfer (the ATOM-3 multi-leg lift, PM6): `from` pays
/// `amt + fee`, `to` receives `amt`, `collector` receives `fee` — fees
/// are REDISTRIBUTION, not destruction, so Σ is conserved exactly.
#[check(terminates)]
#[requires(from@ < (*led).state@.len())]
#[requires(to@ < (*led).state@.len())]
#[requires(collector@ < (*led).state@.len())]
#[requires(from@ != to@ && from@ != collector@ && to@ != collector@)]
#[ensures((^led).stack@ == (*led).stack@)]
#[ensures((^led).state@.len() == (*led).state@.len())]
#[ensures(sum((^led).state@) == sum((*led).state@))]
#[ensures(result == false ==> (^led).state@ == (*led).state@)]
// Success-path FUNCTIONAL correctness (same model as Σ/safety): on success the
// 3-way redistribution is EXACT — `from` pays `amt + fee`, `to` gets `amt`,
// `collector` gets `fee`, every other cell unchanged.
#[ensures(result ==> (^led).state@[from@]@ == (*led).state@[from@]@ - amt@ - fee@)]
#[ensures(result ==> (^led).state@[to@]@ == (*led).state@[to@]@ + amt@)]
#[ensures(result ==> (^led).state@[collector@]@ == (*led).state@[collector@]@ + fee@)]
#[ensures(result ==> forall<i: Int> 0 <= i && i < (*led).state@.len()
          && i != from@ && i != to@ && i != collector@ ==> (^led).state@[i] == (*led).state@[i])]
pub fn ledger_transfer_with_fee(
    led: &mut EvmJournalModel,
    from: usize,
    to: usize,
    collector: usize,
    amt: u64,
    fee: u64,
) -> bool {
    let a = led.state[from];
    let b = led.state[to];
    let c = led.state[collector];
    if u64::MAX - amt < fee {
        return false; // amt + fee overflows: refused, zero mutation
    }
    let total = amt + fee;
    if a < total || b > u64::MAX - amt || c > u64::MAX - fee {
        return false; // underfunded or cap: catchable, zero mutation
    }
    let s0 = snapshot!(led.state@);
    led.state[from] = a - total;
    proof_assert!(led.state@.ext_eq(s0.set(from@, (a - total))));
    proof_assert!(lemma_sum_set(*s0, from@, a - total); true);
    let s1 = snapshot!(led.state@);
    led.state[to] = b + amt;
    proof_assert!(led.state@.ext_eq(s1.set(to@, (b + amt))));
    proof_assert!(lemma_sum_set(*s1, to@, b + amt); true);
    let s2 = snapshot!(led.state@);
    led.state[collector] = c + fee;
    proof_assert!(led.state@.ext_eq(s2.set(collector@, (c + fee))));
    proof_assert!(lemma_sum_set(*s2, collector@, c + fee); true);
    true
}

/// The dust leg (NAC-VAL-3's `< 10¹²` remainder): `amt` is DEBITED from
/// `from` and destroyed — never minted to anyone. Returns the amount
/// actually burned, so conservation is exact:
/// `sum(state') + result == sum(state)`.
#[check(terminates)]
#[requires(from@ < (*led).state@.len())]
#[ensures((^led).stack@ == (*led).stack@)]
#[ensures((^led).state@.len() == (*led).state@.len())]
#[ensures(sum((^led).state@) + result@ == sum((*led).state@))]
#[ensures(result@ <= amt@)]
#[ensures(result == 0u64 ==> (^led).state@ == (*led).state@)]
// result is fully determined by the funding guard (burns `amt` iff funded):
#[ensures(result@ == (if amt@ > 0 && (*led).state@[from@]@ >= amt@ { amt@ } else { 0 }))]
// Functional effect on burn (the body already establishes the set-structure):
// the `from` cell is debited by exactly the burned amount, all else unchanged.
#[ensures(result@ > 0 ==> (^led).state@[from@]@ == (*led).state@[from@]@ - result@)]
#[ensures(result@ > 0 ==> forall<i: Int> 0 <= i && i < (*led).state@.len()
          && i != from@ ==> (^led).state@[i] == (*led).state@[i])]
pub fn ledger_burn(led: &mut EvmJournalModel, from: usize, amt: u64) -> u64 {
    let a = led.state[from];
    if amt == 0 || a < amt {
        return 0; // nothing to burn / underfunded: zero mutation
    }
    let s0 = snapshot!(led.state@);
    led.state[from] = a - amt;
    proof_assert!(led.state@.ext_eq(s0.set(from@, (a - amt))));
    proof_assert!(lemma_sum_set(*s0, from@, a - amt); true);
    amt
}

/// Ledger op alphabet for the system-level composition (PM6 lift).
pub enum LOp {
    Xfer(usize, usize, u64),
    XferFee(usize, usize, usize, u64, u64),
    Burn(usize, u64),
}

/// **ATOM-3 system-level sum, multi-leg (PM6 lift)** — over ANY sequence
/// of plain transfers, fee-carrying transfers and dust burns:
/// `Σ balances(final) + total_burned == Σ balances(initial)` — fees
/// redistribute, dust is debited and never minted, nothing creates
/// value. (Cross-precision legs compose via the proven NAC-VAL-3 floor
/// — PM-A3 unchanged.)
#[check(terminates)]
#[ensures((^led).state@.len() == (*led).state@.len())]
#[ensures(sum((^led).state@) + result@ == sum((*led).state@))]
pub fn theorem_atom3_multi_leg(led: &mut EvmJournalModel, ops: &Vec<LOp>) -> u64 {
    let s0 = snapshot!(sum(led.state@));
    let len0 = snapshot!(led.state@.len());
    let mut burned: u64 = 0;
    let mut i: usize = 0;
    #[variant(ops@.len() - i@)]
    #[invariant(i@ <= ops@.len())]
    #[invariant(led.state@.len() == *len0)]
    #[invariant(sum(led.state@) + burned@ == *s0)]
    while i < ops.len() {
        match &ops[i] {
            LOp::Xfer(from, to, amt) => {
                if *from < led.state.len() && *to < led.state.len() && *from != *to {
                    let _ = ledger_transfer(led, *from, *to, *amt);
                }
            }
            LOp::XferFee(from, to, coll, amt, fee) => {
                if *from < led.state.len()
                    && *to < led.state.len()
                    && *coll < led.state.len()
                    && *from != *to
                    && *from != *coll
                    && *to != *coll
                {
                    let _ = ledger_transfer_with_fee(led, *from, *to, *coll, *amt, *fee);
                }
            }
            LOp::Burn(from, amt) => {
                if *from < led.state.len() && u64::MAX - burned >= *amt {
                    let b = ledger_burn(led, *from, *amt);
                    burned = burned + b;
                }
            }
        }
        i += 1;
    }
    burned
}

/// A value-carrying crossing, protocol-shaped (the ATOM-3 wiring): the
/// caller is debited `amt`, the callee credited `amt − dust` (the
/// NAC-VAL-3 floor, modeled as credit-then-burn), inside a ledger
/// checkpoint frame; `body_ok` abstracts the callee body's outcome.
pub struct ValueCrossing {
    pub from: usize,
    pub to: usize,
    pub amt: u64,
    pub dust: u64,
    pub body_ok: bool,
}

/// **ATOM-3 crossing wiring** — value crossings under the CHECKPOINT
/// PROTOCOL: dust is realized (burned) **only when the crossing
/// commits**; a reverted crossing restores the caller's debit wholesale
/// and burns NOTHING. Over any sequence of crossings:
/// `Σ balances(final) + total_burned == Σ balances(initial)`, and the
/// ledger's checkpoint stack is restored exactly.
#[check(terminates)]
#[ensures((^led).state@.len() == (*led).state@.len())]
#[ensures((^led).stack@.len() == (*led).stack@.len())]
#[ensures(forall<c: Int> 0 <= c && c < (*led).stack@.len()
          ==> (^led).stack@[c] == (*led).stack@[c])]
#[ensures(sum((^led).state@) + result@ == sum((*led).state@))]
pub fn theorem_atom3_crossing_wired(
    led: &mut EvmJournalModel,
    xs: &Vec<ValueCrossing>,
) -> u64 {
    let s0 = snapshot!(sum(led.state@));
    let len0 = snapshot!(led.state@.len());
    let st0 = snapshot!(led.stack@);
    let mut burned: u64 = 0;
    let mut i: usize = 0;
    #[variant(xs@.len() - i@)]
    #[invariant(i@ <= xs@.len())]
    #[invariant(led.state@.len() == *len0)]
    #[invariant(led.stack@.len() == st0.len())]
    #[invariant(forall<c: Int> 0 <= c && c < st0.len()
                ==> led.stack@[c] == st0[c])]
    #[invariant(sum(led.state@) + burned@ == *s0)]
    while i < xs.len() {
        let c = &xs[i];
        if c.from < led.state.len()
            && c.to < led.state.len()
            && c.from != c.to
            && c.dust <= c.amt
        {
            let s_head = snapshot!(sum(led.state@));
            // crossing open: the ledger frame (prod: the A7-rooted
            // snapshot pair around `cross_runtime_transfer`).
            let cp = checkpoint(led);
            // caller debit + callee credit at the floor (credit-then-
            // burn composes the two proven primitives; net effect:
            // from −amt, to +(amt−dust), dust destroyed-on-commit).
            let ok1 = ledger_transfer(led, c.from, c.to, c.amt);
            let b = if ok1 { ledger_burn(led, c.to, c.dust) } else { 0 };
            if ok1 && c.body_ok && u64::MAX - burned >= b {
                // crossing commits: the dust is REALIZED.
                commit(led, cp);
                proof_assert!(sum(led.state@) + b@ == *s_head);
                burned = burned + b;
            } else {
                // crossing reverts: the debit is restored WHOLESALE —
                // nothing is burned (the dust "un-burns").
                revert(led, cp);
                // EJ-2 restored state == the snapshot captured at cp,
                // whose sum is the loop-head sum (EJ-1's capture clause).
                proof_assert!(sum(led.state@) == *s_head);
            }
        }
        i += 1;
    }
    burned
}

/// Michelson-side receipt buckets (S0b — mirrors the M2 twin's
/// `MichelsonJournal` receipt clauses: NAC-J3's `pending' = pending[..rc]`,
/// `backtracked' = backtracked ++ pending[rc..]`, `failed' = failed`).
pub struct MichReceipts {
    pub pending: Vec<u64>,
    pub backtracked: Vec<u64>,
    pub failed: Vec<u64>,
    /// Append-only emission log (ghost audit trail, S2): every EmitMich
    /// lands here AND in pending; migration never touches it. Makes the
    /// conservation law exact: |pending| + |backtracked| − |emitted| is
    /// invariant under every operation.
    pub emitted: Vec<u64>,
}

/// The model world: one journal per runtime + the receipt buckets.
pub struct World {
    pub evm: EvmJournalModel,
    pub mich: EvmJournalModel,
    pub rcpt: MichReceipts,
    /// The tez ledger (account balances), revert-scoped like prod's
    /// accounts subtree under the A7 snapshot root (cf. NAC-BURN read).
    pub ledger: EvmJournalModel,
    /// Total dust REALIZED by committed value crossings (NAC-VAL-3's
    /// floor remainder). Monotone: a reverted crossing restores the
    /// caller's debit wholesale and never increments this.
    pub burned: u64,
}

pub enum Outcome {
    Applied,
    /// Catchable operation revert (4xx class).
    Reverted,
    /// Block abort (5xx class) — reachable ONLY from kernel-internal
    /// faults, which are not expressible in the user alphabet `Prog`
    /// (ATOM-4's architecture statement; adds no prod coverage — I-12).
    Aborted,
}

/// The 5xx class is inhabited: a kernel-internal fault aborts the block.
/// (Counterfactual companion of `serve`'s no-user-abort clause.)
#[check(terminates)]
#[ensures(match result { Outcome::Aborted => true, _ => false })]
pub fn kernel_fault() -> Outcome {
    Outcome::Aborted
}

/// Unified program tree (side in the op): `CracToMich(body, catch, k)`
/// is the EVM-side gateway call (catch = low-level call + check);
/// `CracToEvm(body, k)` is the Michelson-side call (group semantics, no
/// catch — a failed callee fails the group).
pub enum Prog {
    Done,
    WriteEvm(u64, Box<Prog>),
    WriteMich(u64, Box<Prog>),
    /// Emit a Michelson receipt (a sub-operation record) — S0b.
    EmitMich(u64, Box<Prog>),
    /// Fail with a FAILED receipt recorded (the Failed-root clause) — S2.
    FailMich(u64),
    /// Value transfer on the ledger (ATOM-3): from, to, amount. An
    /// underfunded/overflowing transfer is a catchable failure.
    Transfer(usize, usize, u64, Box<Prog>),
    Fail,
    /// Value-carrying crossing (the ATOM-3 recursive wiring): from, to,
    /// amt, dust, body, catch, continuation. The caller is debited
    /// `amt`, the callee credited `amt − dust` (NAC-VAL-3 floor as
    /// credit-then-burn); the dust is REALIZED only if the crossing
    /// commits.
    CracValToMich(usize, usize, u64, u64, Box<Prog>, bool, Box<Prog>),
    CracToMich(Box<Prog>, bool, Box<Prog>),
    CracToEvm(Box<Prog>, Box<Prog>),
}

/// Length accessor for the guards (immutable borrow).
#[check(terminates)]
#[ensures(result@ == ej.state@.len())]
pub fn state_len_lite(ej: &EvmJournalModel) -> usize {
    ej.state.len()
}

/// Receipt migration on frame revert — the NAC-J3 receipt clauses at the
/// lite model: pending truncated to the mark, the drained tail appended to
/// backtracked IN ORDER (never vanished), failed untouched.
#[check(terminates)]
#[requires(mark@ <= (*r).pending@.len())]
#[ensures((^r).pending@.len() == mark@)]
#[ensures(forall<j: Int> 0 <= j && j < mark@
          ==> (^r).pending@[j] == (*r).pending@[j])]
#[ensures((^r).backtracked@.len()
          == (*r).backtracked@.len() + ((*r).pending@.len() - mark@))]
#[ensures(forall<j: Int> 0 <= j && j < (*r).backtracked@.len()
          ==> (^r).backtracked@[j] == (*r).backtracked@[j])]
#[ensures(forall<j: Int> 0 <= j && j < (*r).pending@.len() - mark@
          ==> (^r).backtracked@[(*r).backtracked@.len() + j]
              == (*r).pending@[mark@ + j])]
#[ensures((^r).failed@ == (*r).failed@)]
#[ensures((^r).emitted@ == (*r).emitted@)]
pub fn migrate_pending(r: &mut MichReceipts, mark: usize) {
    let p0 = snapshot!(r.pending@);
    let b0 = snapshot!(r.backtracked@);
    let mut i: usize = mark;
    #[invariant(mark@ <= i@ && i@ <= p0.len())]
    #[invariant(r.pending@ == *p0)]
    #[invariant(r.backtracked@.len() == b0.len() + (i@ - mark@))]
    #[invariant(forall<j: Int> 0 <= j && j < b0.len()
                ==> r.backtracked@[j] == b0[j])]
    #[invariant(forall<j: Int> 0 <= j && j < i@ - mark@
                ==> r.backtracked@[b0.len() + j] == p0[mark@ + j])]
    #[variant(p0.len() - i@)]
    while i < r.pending.len() {
        let x = r.pending[i];
        r.backtracked.push(x);
        i += 1;
    }
    #[invariant(mark@ <= r.pending@.len())]
    #[invariant(forall<j: Int> 0 <= j && j < r.pending@.len()
                ==> r.pending@[j] == p0[j])]
    #[invariant(r.backtracked@.len() == b0.len() + (p0.len() - mark@))]
    #[invariant(forall<j: Int> 0 <= j && j < b0.len()
                ==> r.backtracked@[j] == b0[j])]
    #[invariant(forall<j: Int> 0 <= j && j < p0.len() - mark@
                ==> r.backtracked@[b0.len() + j] == p0[mark@ + j])]
    #[variant(r.pending@.len())]
    while r.pending.len() > mark {
        r.pending.pop();
    }
}

/// The dispatch loop with the gateway crossing block (checkpoint pair;
/// recurse; matched commit-or-revert — lockstep EJ-4 by construction).
/// Frame discipline as ensures: every pre-existing checkpoint of BOTH
/// journals is live and untouched, stack depths restored (I-6 by
/// construction).
///
/// Path A functional clauses (`Done`, single journaled crossing) use this:
#[logic(open)]
pub fn pdone(p: Prog) -> bool {
    pearlite! { match p { Prog::Done => true, _ => false } }
}

#[check(terminates)]
#[variant(fuel@)]
#[ensures((^w).evm.stack@.len() == (*w).evm.stack@.len())]
#[ensures((^w).mich.stack@.len() == (*w).mich.stack@.len())]
#[ensures(forall<c: Int> 0 <= c && c < (*w).evm.stack@.len()
          ==> (^w).evm.stack@[c] == (*w).evm.stack@[c])]
#[ensures(forall<c: Int> 0 <= c && c < (*w).mich.stack@.len()
          ==> (^w).mich.stack@[c] == (*w).mich.stack@[c])]
#[ensures((^w).rcpt.pending@.len() >= (*w).rcpt.pending@.len())]
#[ensures(forall<j: Int> 0 <= j && j < (*w).rcpt.pending@.len()
          ==> (^w).rcpt.pending@[j] == (*w).rcpt.pending@[j])]
#[ensures((^w).rcpt.backtracked@.len() >= (*w).rcpt.backtracked@.len())]
#[ensures(forall<j: Int> 0 <= j && j < (*w).rcpt.backtracked@.len()
          ==> (^w).rcpt.backtracked@[j] == (*w).rcpt.backtracked@[j])]
#[ensures((^w).rcpt.failed@.len() >= (*w).rcpt.failed@.len())]
#[ensures(forall<j: Int> 0 <= j && j < (*w).rcpt.failed@.len()
          ==> (^w).rcpt.failed@[j] == (*w).rcpt.failed@[j])]
// Receipt accounting (S2, exact): emissions are append-only, and
// |pending| + |backtracked| − |emitted| is INVARIANT — a migration moves,
// an emission adds to both sides, nothing deletes or duplicates.
#[ensures((^w).rcpt.emitted@.len() >= (*w).rcpt.emitted@.len())]
#[ensures(forall<j: Int> 0 <= j && j < (*w).rcpt.emitted@.len()
          ==> (^w).rcpt.emitted@[j] == (*w).rcpt.emitted@[j])]
#[ensures((^w).rcpt.pending@.len() + (^w).rcpt.backtracked@.len()
            - (^w).rcpt.emitted@.len()
          == (*w).rcpt.pending@.len() + (*w).rcpt.backtracked@.len()
            - (*w).rcpt.emitted@.len())]
// ATOM-4-lite: no user-reachable outcome is a block abort — every failure
// expressible in the user alphabet is the catchable Reverted.
#[ensures(match result { Outcome::Aborted => false, _ => true })]
// ATOM-3: ledger frame discipline + SUPPLY CONSERVATION MODULO REALIZED
// DUST — no path through the dispatch loop mints value; destruction is
// exactly the dust of COMMITTED value crossings, tracked in `burned`
// (monotone; a caught revert un-burns by restoring the debit wholesale).
#[ensures((^w).ledger.stack@.len() == (*w).ledger.stack@.len())]
#[ensures(forall<c: Int> 0 <= c && c < (*w).ledger.stack@.len()
          ==> (^w).ledger.stack@[c] == (*w).ledger.stack@[c])]
#[ensures((^w).burned@ >= (*w).burned@)]
#[ensures(sum((^w).ledger.state@) + (^w).burned@
          == sum((*w).ledger.state@) + (*w).burned@)]
// Path A — functional-success on the LITERAL serve (start: the trivial program).
// `Done` commits with no ledger effect (the identity fold).
#[ensures(match p {
    Prog::Done => (^w).ledger.state@ == (*w).ledger.state@
        && (^w).burned == (*w).burned
        && (fuel@ > 0 ==> (match result { Outcome::Applied => true, _ => false })),
    _ => true,
})]
// Path A — functional-success on the LITERAL serve, for a single JOURNALED
// crossing with a ledger-neutral (`Done`) body + continuation and no `catch`
// (so `Applied ⟺ the crossing committed). On `Applied` the crossing is realized
// exactly: source `−amt`, dest `+(amt−dust)`, all else unchanged, `burned += dust`.
// (`catch == false` excludes the catch-after-revert path, where `Applied` could
// hold with the ledger reverted.)
#[ensures(match p {
    Prog::CracValToMich(from, to, amt, dust, body, catch, k) =>
        (pdone(**body) && pdone(**k) && *catch == false
         && from@ < (*w).ledger.state@.len() && to@ < (*w).ledger.state@.len()
         && from@ != to@ && dust@ <= amt@ && fuel@ > 1
         && (match result { Outcome::Applied => true, _ => false }))
        ==> ((^w).ledger.state@[from@]@ == (*w).ledger.state@[from@]@ - amt@
             && (^w).ledger.state@[to@]@ == (*w).ledger.state@[to@]@ + amt@ - dust@
             && (^w).burned@ == (*w).burned@ + dust@
             && (forall<i: Int> 0 <= i && i < (*w).ledger.state@.len()
                 && i != from@ && i != to@
                 ==> (^w).ledger.state@[i] == (*w).ledger.state@[i])),
    _ => true,
})]
pub fn serve(w: &mut World, p: &Prog, fuel: u64) -> Outcome {
    if fuel == 0 {
        return Outcome::Reverted; // budget-refused: catchable (NAC-DEPTH-like)
    }
    match p {
        Prog::Done => Outcome::Applied,
        Prog::Fail => Outcome::Reverted,
        Prog::FailMich(t) => {
            w.rcpt.failed.push(*t);
            Outcome::Reverted
        }
        Prog::Transfer(from, to, amt, k) => {
            if *from >= w.ledger.state.len()
                || *to >= w.ledger.state.len()
                || *from == *to
            {
                return Outcome::Reverted; // malformed: catchable
            }
            if !ledger_transfer(&mut w.ledger, *from, *to, *amt) {
                return Outcome::Reverted; // underfunded/cap: catchable
            }
            serve(w, k, fuel - 1)
        }
        Prog::WriteEvm(x, k) => {
            write(&mut w.evm, *x);
            serve(w, k, fuel - 1)
        }
        Prog::WriteMich(x, k) => {
            write(&mut w.mich, *x);
            serve(w, k, fuel - 1)
        }
        Prog::EmitMich(x, k) => {
            w.rcpt.pending.push(*x);
            w.rcpt.emitted.push(*x);
            serve(w, k, fuel - 1)
        }
        Prog::CracValToMich(from, to, amt, dust, body, catch, k) => {
            if *from >= state_len_lite(&w.ledger)
                || *to >= state_len_lite(&w.ledger)
                || *from == *to
                || *dust > *amt
            {
                return Outcome::Reverted; // refused pre-mutation: catchable
            }
            let cp_e = checkpoint(&mut w.evm);
            let cp_m = checkpoint(&mut w.mich);
            let cp_l = checkpoint(&mut w.ledger);
            let mark = w.rcpt.pending.len();
            let s_head = snapshot!(sum(w.ledger.state@));
            // `burned` is revert-scoped like the rest of the state: an
            // outer revert UN-REALIZES the dust of inner committed
            // crossings (in prod the dust is implicit in the restored
            // balances — there is no counter to roll back).
            let b0 = w.burned;
            // value legs, inside the frame: debit amt, credit the floor.
            let ok1 = ledger_transfer(&mut w.ledger, *from, *to, *amt);
            let b = if ok1 { ledger_burn(&mut w.ledger, *to, *dust) } else { 0 };
            if !ok1 {
                // underfunded/cap: the crossing fails before the body —
                // catchable, the frame closes by revert (zero net effect).
                revert(&mut w.evm, cp_e);
                revert(&mut w.mich, cp_m);
                revert(&mut w.ledger, cp_l);
                w.burned = b0;
                migrate_pending(&mut w.rcpt, mark);
                proof_assert!(sum(w.ledger.state@) == *s_head);
                return if *catch {
                    serve(w, k, fuel - 1)
                } else {
                    Outcome::Reverted
                };
            }
            let r = serve(w, body, fuel - 1);
            match r {
                Outcome::Applied => {
                    if u64::MAX - w.burned >= b {
                        // crossing commits: the dust is REALIZED.
                        commit(&mut w.evm, cp_e);
                        commit(&mut w.mich, cp_m);
                        commit(&mut w.ledger, cp_l);
                        w.burned = w.burned + b;
                        serve(w, k, fuel - 1)
                    } else {
                        // burned-counter headroom exhausted (model
                        // artifact): refuse by revert — un-burns.
                        revert(&mut w.evm, cp_e);
                        revert(&mut w.mich, cp_m);
                        revert(&mut w.ledger, cp_l);
                        w.burned = b0;
                        migrate_pending(&mut w.rcpt, mark);
                        proof_assert!(sum(w.ledger.state@) == *s_head);
                        if *catch {
                            serve(w, k, fuel - 1)
                        } else {
                            Outcome::Reverted
                        }
                    }
                }
                Outcome::Reverted => {
                    // the callee failed: the WHOLE crossing reverts —
                    // the debit is restored wholesale, NOTHING burns
                    // (incl. the dust of INNER committed crossings).
                    revert(&mut w.evm, cp_e);
                    revert(&mut w.mich, cp_m);
                    revert(&mut w.ledger, cp_l);
                    w.burned = b0;
                    migrate_pending(&mut w.rcpt, mark);
                    proof_assert!(sum(w.ledger.state@) == *s_head);
                    if *catch {
                        serve(w, k, fuel - 1)
                    } else {
                        Outcome::Reverted
                    }
                }
                Outcome::Aborted => {
                    proof_assert!(false);
                    Outcome::Aborted
                }
            }
        }
        Prog::CracToMich(body, catch, k) => {
            let cp_e = checkpoint(&mut w.evm);
            let cp_m = checkpoint(&mut w.mich);
            let cp_l = checkpoint(&mut w.ledger);
            let mark = w.rcpt.pending.len();
            let b0 = w.burned;
            let r = serve(w, body, fuel - 1);
            match r {
                Outcome::Applied => {
                    commit(&mut w.evm, cp_e);
                    commit(&mut w.mich, cp_m);
                    commit(&mut w.ledger, cp_l);
                    serve(w, k, fuel - 1)
                }
                Outcome::Reverted => {
                    revert(&mut w.evm, cp_e);
                    revert(&mut w.mich, cp_m);
                    revert(&mut w.ledger, cp_l);
                    w.burned = b0;
                    migrate_pending(&mut w.rcpt, mark);
                    if *catch {
                        serve(w, k, fuel - 1) // caller keeps its own work
                    } else {
                        Outcome::Reverted // require(success): propagate
                    }
                }
                Outcome::Aborted => {
                    // unreachable: the callee's contract excludes Aborted
                    proof_assert!(false);
                    Outcome::Aborted
                }
            }
        }
        Prog::CracToEvm(body, k) => {
            let cp_e = checkpoint(&mut w.evm);
            let cp_m = checkpoint(&mut w.mich);
            let cp_l = checkpoint(&mut w.ledger);
            let mark = w.rcpt.pending.len();
            let b0 = w.burned;
            let r = serve(w, body, fuel - 1);
            match r {
                Outcome::Applied => {
                    commit(&mut w.evm, cp_e);
                    commit(&mut w.mich, cp_m);
                    commit(&mut w.ledger, cp_l);
                    serve(w, k, fuel - 1)
                }
                Outcome::Reverted => {
                    revert(&mut w.evm, cp_e);
                    revert(&mut w.mich, cp_m);
                    revert(&mut w.ledger, cp_l);
                    w.burned = b0;
                    migrate_pending(&mut w.rcpt, mark);
                    Outcome::Reverted // Michelson group: no catch
                }
                Outcome::Aborted => {
                    proof_assert!(false);
                    Outcome::Aborted
                }
            }
        }
    }
}

/// **ATOM-1(a)-lite — a caught failing crossing restores the world
/// exactly**: for ANY callee program `body` and any fuel, the gateway
/// crossing block with a catching caller leaves both runtimes\u2019 views and
/// stacks exactly as they were — the callee leaves no trace.
#[check(terminates)]
#[ensures(match result {
    Outcome::Reverted =>
        (^w).evm.state@ == (*w).evm.state@
        && (^w).mich.state@ == (*w).mich.state@
        // ATOM-1(b) — the receipt clauses of NAC-J3:
        && (^w).rcpt.pending@ == (*w).rcpt.pending@          // own pending restored exactly
        && (^w).rcpt.backtracked@.len() >= (*w).rcpt.backtracked@.len() // migrated, never vanished
        // failed IMMUNE to revert: the subtree's Failed receipts survive
        && (^w).rcpt.failed@.len() >= (*w).rcpt.failed@.len()
        && (forall<j: Int> 0 <= j && j < (*w).rcpt.failed@.len()
            ==> (^w).rcpt.failed@[j] == (*w).rcpt.failed@[j])
        // EXACT accounting across the catch: pending restored, so the
        // backtracked growth equals EXACTLY the subtree's emissions —
        // nothing vanished, nothing duplicated.
        && (^w).rcpt.backtracked@.len()
           == (*w).rcpt.backtracked@.len()
              + ((^w).rcpt.emitted@.len() - (*w).rcpt.emitted@.len()),
    Outcome::Applied => true,
    Outcome::Aborted => false,
})]
#[ensures((^w).evm.stack@.len() == (*w).evm.stack@.len())]
#[ensures((^w).mich.stack@.len() == (*w).mich.stack@.len())]
pub fn theorem_atom1_catch_restores(w: &mut World, body: &Prog, fuel: u64) -> Outcome {
    let se = snapshot!(w.evm.state@);
    let sm = snapshot!(w.mich.state@);
    let sp = snapshot!(w.rcpt.pending@);
    let cp_e = checkpoint(&mut w.evm);
    let cp_m = checkpoint(&mut w.mich);
    let mark = w.rcpt.pending.len();
    let r = serve(w, body, fuel);
    match r {
        Outcome::Applied => {
            commit(&mut w.evm, cp_e);
            commit(&mut w.mich, cp_m);
            Outcome::Applied
        }
        Outcome::Reverted => {
            revert(&mut w.evm, cp_e);
            revert(&mut w.mich, cp_m);
            migrate_pending(&mut w.rcpt, mark);
            proof_assert!(w.evm.state@ == *se && w.mich.state@ == *sm);
            proof_assert!(w.rcpt.pending@.ext_eq(*sp));
            Outcome::Reverted
        }
        Outcome::Aborted => {
            proof_assert!(false);
            Outcome::Aborted
        }
    }
}

/// **ATOM-2-lite — a Michelson `FAILWITH` erases the whole group, through
/// committed EVM children** (the consequence half; the MIR trigger is
/// assumption A13). The group is wrapped in the gateway crossing block
/// with **no catch** (Michelson group semantics): if the group fails —
/// even after inner `CracToEvm` crossings already **committed** — both
/// runtimes' views and the caller's pending receipts are restored exactly,
/// the group's receipts are migrated (never vanished), failed receipts
/// survive. The "through committed children" force comes from EJ-3:
/// an inner commit preserves the outer checkpoint's capture.
#[check(terminates)]
#[ensures(match result {
    Outcome::Reverted =>
        (^w).evm.state@ == (*w).evm.state@
        && (^w).mich.state@ == (*w).mich.state@
        && (^w).rcpt.pending@ == (*w).rcpt.pending@
        && (^w).rcpt.backtracked@.len()
           == (*w).rcpt.backtracked@.len()
              + ((^w).rcpt.emitted@.len() - (*w).rcpt.emitted@.len())
        && (^w).rcpt.failed@.len() >= (*w).rcpt.failed@.len()
        && (forall<j: Int> 0 <= j && j < (*w).rcpt.failed@.len()
            ==> (^w).rcpt.failed@[j] == (*w).rcpt.failed@[j]),
    Outcome::Applied => true,
    Outcome::Aborted => false,
})]
#[ensures((^w).evm.stack@.len() == (*w).evm.stack@.len())]
#[ensures((^w).mich.stack@.len() == (*w).mich.stack@.len())]
pub fn theorem_atom2_failwith_erases_group(
    w: &mut World,
    group: &Prog,
    fuel: u64,
) -> Outcome {
    let se = snapshot!(w.evm.state@);
    let sm = snapshot!(w.mich.state@);
    let sp = snapshot!(w.rcpt.pending@);
    let cp_e = checkpoint(&mut w.evm);
    let cp_m = checkpoint(&mut w.mich);
    let mark = w.rcpt.pending.len();
    let r = serve(w, group, fuel);
    match r {
        Outcome::Applied => {
            commit(&mut w.evm, cp_e);
            commit(&mut w.mich, cp_m);
            Outcome::Applied
        }
        Outcome::Reverted => {
            // Michelson group semantics: no catch — full erasure.
            revert(&mut w.evm, cp_e);
            revert(&mut w.mich, cp_m);
            migrate_pending(&mut w.rcpt, mark);
            proof_assert!(w.evm.state@ == *se && w.mich.state@ == *sm);
            proof_assert!(w.rcpt.pending@.ext_eq(*sp));
            Outcome::Reverted
        }
        Outcome::Aborted => {
            proof_assert!(false);
            Outcome::Aborted
        }
    }
}

/// **ATOM-3 — supply conservation modulo realized dust**: for ANY
/// program of the user alphabet — across transfers, VALUE-CARRYING
/// crossings, catches and reverts —
/// `Σ ledger(final) + burned(final) == Σ ledger(initial) + burned(initial)`
/// and `burned` is monotone: no path mints value; destruction is
/// exactly the dust of COMMITTED crossings (a caught revert un-burns by
/// restoring the caller's debit wholesale). Programs without value
/// crossings get the old exact conservation as the `burned' == burned`
/// special case. (PM-A3: cross-precision composes via the proven
/// NAC-VAL-3 floor; fee redistribution proved separately in
/// `theorem_atom3_multi_leg`.)
#[check(terminates)]
#[ensures((^w).burned@ >= (*w).burned@)]
#[ensures(sum((^w).ledger.state@) + (^w).burned@
          == sum((*w).ledger.state@) + (*w).burned@)]
pub fn theorem_atom3_supply_conserved(w: &mut World, p: &Prog, fuel: u64) -> Outcome {
    serve(w, p, fuel)
}

/// **ATOM-4-lite — no user-reachable block abort**: for any program of
/// the user alphabet, any world, any fuel, the outcome is Applied or the
/// catchable Reverted — never Aborted. The 5xx class is inhabited only
/// by kernel-internal faults (`kernel_fault`), which the user alphabet
/// cannot express. Honesty note: this is the ARCHITECTURE statement; it
/// adds no production coverage (the I-12 mediation — is prod's
/// user-reachable error surface contained in the 4xx variants on every
/// serve path — is untouched).
#[check(terminates)]
#[ensures(match result { Outcome::Aborted => false, _ => true })]
pub fn theorem_atom4_no_user_abort(w: &mut World, p: &Prog, fuel: u64) -> Outcome {
    serve(w, p, fuel)
}

// ===========================================================================
// S2-full step 2 — the dispatch loop driven by the REAL M2 journal twin
// (twin::MichelsonJournalModel + twin::ModelHost): push_external_checkpoint
// / checkpoint(host, root) at the crossing open, commit_frame /
// revert_frame at the close — prod's frame protocol, the recopied logic.
// ===========================================================================
use crate::twin::{inv_j, linked, opt_view, MichelsonJournalModel, ModelHost};

/// Twin-driven world: the Michelson half is the real M2 journal twin.
pub struct WorldT {
    pub mj: MichelsonJournalModel,
    pub host: ModelHost,
}

/// Twin-side op alphabet (Michelson half; the EVM/ledger halves are the
/// lite model's, already covered — ledger note PM-S2F).
pub enum ProgT {
    Done,
    WriteMich(u64, Box<ProgT>),
    EmitMich(Box<ProgT>),
    FailWith,
    Crac(Box<ProgT>, bool, Box<ProgT>),
    /// Prod's TWO-LAYER protocol (PM-S2F.2 closed): the callee pairs its
    /// own checkpoint with checkpoint_commit/checkpoint_revert, the frame
    /// close then takes revert_frame's early-return path on failure —
    /// prod's common failure shape (`cross_runtime_transfer` pattern).
    CracProd(Box<ProgT>, bool, Box<ProgT>),
}

/// One-byte payload (audited stand-in; payload content is opaque).
#[check(terminates)]
#[ensures(result@.len() == 1)]
#[ensures(result@[0]@ == x@ % 256)]
pub fn byte_vec(x: u64) -> Vec<u8> {
    let mut v: Vec<u8> = Vec::new();
    v.push((x % 256) as u8);
    v
}

/// The twin-driven dispatch loop. The crossing block drives the
/// verbatim-recopied `michelson_journal.rs` frame machinery in the
/// canonical CRAC order — a SPECIALIZATION of prod's call discipline,
/// not its verbatim shape (PM-S2F): prod opens the frame in revm's
/// JournalTr::checkpoint for every EVM frame, takes the A7 snapshot
/// later and callee-side (`cross_runtime_transfer:1045` /
/// `ensure_alias:1060`), and interposes callee-side checkpoint_commit/
/// checkpoint_revert that this loop does not compose.
#[check(terminates)]
#[variant(fuel@)]
#[requires(inv_j(w.mj) && linked(w.mj, w.host))]
#[requires(root@ < w.host.user@.len())]
#[requires(w.host.user@[root@] != None)]
#[ensures(inv_j((^w).mj) && linked((^w).mj, (^w).host))]
#[ensures((^w).mj.external_checkpoints@.len() == w.mj.external_checkpoints@.len())]
#[ensures(forall<i: Int> 0 <= i && i < w.mj.external_checkpoints@.len()
          ==> (^w).mj.external_checkpoints@[i] == w.mj.external_checkpoints@[i])]
#[ensures((^w).mj.snapshots@.len() >= w.mj.snapshots@.len())]
#[ensures(forall<i: Int> 0 <= i && i < w.mj.snapshots@.len()
          ==> (^w).mj.snapshots@[i] == w.mj.snapshots@[i])]
#[ensures((^w).host.user@.len() == w.host.user@.len())]
#[ensures((^w).host.user@[root@] != None)]
#[ensures(forall<i: Int> 0 <= i && i < w.mj.snapshots@.len()
          ==> (^w).host.snaps@[i] == w.host.snaps@[i])]
#[ensures((^w).mj.pending@.len() >= w.mj.pending@.len())]
#[ensures(forall<i: Int> 0 <= i && i < w.mj.pending@.len()
          ==> (^w).mj.pending@[i] == w.mj.pending@[i])]
#[ensures((^w).mj.failed@.len() >= w.mj.failed@.len())]
#[ensures(forall<i: Int> 0 <= i && i < w.mj.failed@.len()
          ==> (^w).mj.failed@[i] == w.mj.failed@[i])]
#[ensures((^w).mj.next_receipt_seq@ >= w.mj.next_receipt_seq@)]
#[ensures(match result { Outcome::Aborted => false, _ => true })]
#[ensures(emit_free(p, fuel@) ==> result == pure_outcome(p, fuel@))]
#[ensures(emit_free(p, fuel@)
          ==> view_matches(pure_write(p, fuel@),
                           opt_view(w.host.user@[root@]),
                           opt_view((^w).host.user@[root@])))]
// Under seq HEADROOM (the MAX guard provably never fires), the receipt
// dimension is a pure function of (program, fuel) too:
#[ensures(w.mj.next_receipt_seq@ + pure_emits(p, fuel@) <= u64::MAX@
          ==> result == pure_outcome(p, fuel@))]
#[ensures(w.mj.next_receipt_seq@ + pure_emits(p, fuel@) <= u64::MAX@
          ==> (^w).mj.next_receipt_seq@
              == w.mj.next_receipt_seq@ + pure_emits(p, fuel@))]
#[ensures(w.mj.next_receipt_seq@ + pure_emits(p, fuel@) <= u64::MAX@
          ==> (^w).mj.pending@.len()
              == w.mj.pending@.len() + pure_pending(p, fuel@))]
#[ensures(w.mj.next_receipt_seq@ + pure_emits(p, fuel@) <= u64::MAX@
          ==> forall<i: Int> 0 <= i && i < pure_pending(p, fuel@)
              ==> (^w).mj.pending@[w.mj.pending@.len() + i].seq@
                  == aoff(p, fuel@, w.mj.next_receipt_seq@)[i])]
pub fn serve_t(w: &mut WorldT, p: &ProgT, root: usize, fuel: u64) -> Outcome {
    if fuel == 0 {
        return Outcome::Reverted; // budget-refused: catchable
    }
    match p {
        ProgT::Done => Outcome::Applied,
        ProgT::FailWith => Outcome::Reverted,
        ProgT::WriteMich(x, k) => {
            let v = byte_vec(*x);
            w.host.user_write(root, v);
            serve_t(w, k, root, fuel - 1)
        }
        ProgT::EmitMich(k) => {
            // POLARITY DELTA (PM-S2F.3): the model treats seq exhaustion as
            // a catchable failure; prod's claim_receipt_seq panics
            // (checked_add().expect() = block abort). Unreachable in
            // practice (2^64 receipts/block, A4).
            proof_assert!(lemma_emits_nonneg(k, fuel@ - 1); true);
            proof_assert!(lemma_aoff_len(k, fuel@ - 1, w.mj.next_receipt_seq@ + 1); true);
            let n0 = snapshot!(w.mj.next_receipt_seq@);
            let l0 = snapshot!(w.mj.pending@.len());
            if w.mj.next_receipt_seq == u64::MAX {
                return Outcome::Reverted;
            }
            w.mj.push_pending_crac_receipt();
            let r = serve_t(w, k, root, fuel - 1);
            proof_assert!(lemma_singleton_ix(*n0); true);
            proof_assert!(lemma_concat_ix(Seq::singleton(*n0),
                                          aoff(k, fuel@ - 1, *n0 + 1)); true);
            r
        }
        ProgT::CracProd(body, catch, k) => {
            let n0 = snapshot!(w.mj.next_receipt_seq@);
            proof_assert!(lemma_emits_nonneg(body, fuel@ - 1); true);
            proof_assert!(lemma_emits_nonneg(k, fuel@ - 1); true);
            proof_assert!(lemma_aoff_len(body, fuel@ - 1, w.mj.next_receipt_seq@); true);
            proof_assert!(lemma_aoff_len(
                k, fuel@ - 1,
                w.mj.next_receipt_seq@ + pure_emits(body, fuel@ - 1)); true);
            let s0 = snapshot!(w.mj.snapshots@);
            let h0 = snapshot!(w.host.snaps@);
            let p0 = snapshot!(w.mj.pending@);
            let f0 = snapshot!(w.mj.failed@);
            // FRAME layer open (revm JournalTr::checkpoint):
            w.mj.push_external_checkpoint();
            // CALLEE layer: the A7 snapshot, callee-side
            let idx = w.mj.checkpoint(&mut w.host, root);
            proof_assert!(match pure_outcome(body, fuel@ - 1) {
                Outcome::Applied =>
                    pure_emits(p, fuel@)
                        == pure_emits(body, fuel@ - 1) + pure_emits(k, fuel@ - 1)
                    && pure_pending(p, fuel@)
                        == pure_pending(body, fuel@ - 1) + pure_pending(k, fuel@ - 1)
                    && aoff(p, fuel@, *n0)
                        == aoff(body, fuel@ - 1, *n0)
                            .concat(aoff(k, fuel@ - 1, *n0 + pure_emits(body, fuel@ - 1))),
                Outcome::Reverted =>
                    pure_emits(p, fuel@)
                        == pure_emits(body, fuel@ - 1)
                            + if *catch { pure_emits(k, fuel@ - 1) } else { 0 }
                    && pure_pending(p, fuel@)
                        == if *catch { pure_pending(k, fuel@ - 1) } else { 0 }
                    && aoff(p, fuel@, *n0)
                        == if *catch {
                            aoff(k, fuel@ - 1, *n0 + pure_emits(body, fuel@ - 1))
                        } else { Seq::empty() },
                Outcome::Aborted => true,
            });
            proof_assert!(w.mj.external_checkpoints@[w.mj.external_checkpoints@.len() - 1]
                          .snapshot_watermark@ == s0.len());
            proof_assert!(w.mj.external_checkpoints@[w.mj.external_checkpoints@.len() - 1]
                          .receipt_count@ == p0.len());
            proof_assert!(w.mj.snapshots@[s0.len()].from == root);
            proof_assert!(opt_view(w.host.snaps@[s0.len()])
                          == opt_view(w.host.user@[root@]));
            proof_assert!(opt_view(w.host.snaps@[s0.len()]) != None);
            let r = serve_t(w, body, root, fuel - 1);
            proof_assert!(forall<i: Int> 0 <= i && i < s0.len()
                          ==> w.host.snaps@[i] == h0[i]);
            proof_assert!(w.mj.external_checkpoints@[w.mj.external_checkpoints@.len() - 1]
                          .snapshot_watermark@ == s0.len());
            proof_assert!(w.mj.external_checkpoints@[w.mj.external_checkpoints@.len() - 1]
                          .receipt_count@ == p0.len());
            match r {
                Outcome::Applied => {
                    w.mj.checkpoint_commit(&mut w.host, idx); // callee success
                    w.mj.commit_frame(&mut w.host);           // frame close
                    proof_assert!(forall<i: Int> 0 <= i && i < s0.len()
                                  ==> w.host.snaps@[i] == h0[i]);
                    proof_assert!(w.host.user@[root@] != None);
                    proof_assert!(forall<i: Int> 0 <= i && i < p0.len()
                                  ==> w.mj.pending@[i] == p0[i]);
                    proof_assert!(forall<i: Int> 0 <= i && i < f0.len()
                                  ==> w.mj.failed@[i] == f0[i]);
                    // hop A (headroom-guarded): the body's suffix, in the
                    // post-commit state — body content-IH + commit equality.
                    proof_assert!(*n0 + pure_emits(p, fuel@) <= u64::MAX@
                        ==> forall<i: Int>
                            0 <= i && i < pure_pending(body, fuel@ - 1)
                            ==> w.mj.pending@[p0.len() + i].seq@
                                == aoff(body, fuel@ - 1, *n0)[i]);
                    proof_assert!(*n0 + pure_emits(p, fuel@) <= u64::MAX@
                        ==> w.mj.pending@.len()
                            == p0.len() + pure_pending(body, fuel@ - 1)
                            && w.mj.next_receipt_seq@
                                == *n0 + pure_emits(body, fuel@ - 1));
                    let r2 = serve_t(w, k, root, fuel - 1);
                    proof_assert!(lemma_concat_ix(
                        aoff(body, fuel@ - 1, *n0),
                        aoff(k, fuel@ - 1, *n0 + pure_emits(body, fuel@ - 1))); true);
                    // hops A'/B/C (headroom-guarded): body suffix lifted
                    // through k's prefix preservation; k suffix re-based;
                    // combination through the concat instances.
                    proof_assert!(*n0 + pure_emits(p, fuel@) <= u64::MAX@
                        ==> forall<i: Int>
                            0 <= i && i < pure_pending(body, fuel@ - 1)
                            ==> w.mj.pending@[p0.len() + i].seq@
                                == aoff(body, fuel@ - 1, *n0)[i]);
                    proof_assert!(*n0 + pure_emits(p, fuel@) <= u64::MAX@
                        ==> forall<i: Int>
                            0 <= i && i < pure_pending(k, fuel@ - 1)
                            ==> w.mj.pending@[p0.len() + pure_pending(body, fuel@ - 1) + i].seq@
                                == aoff(k, fuel@ - 1, *n0 + pure_emits(body, fuel@ - 1))[i]);
                    proof_assert!(*n0 + pure_emits(p, fuel@) <= u64::MAX@
                        ==> forall<i: Int>
                            0 <= i && i < pure_pending(p, fuel@)
                            ==> w.mj.pending@[p0.len() + i].seq@
                                == aoff(p, fuel@, *n0)[i]);
                    r2
                }
                Outcome::Reverted => {
                    proof_assert!(w.mj.snapshots@[s0.len()].from == root);
                    proof_assert!(opt_view(w.host.snaps@[s0.len()]) != None);
                    w.mj.checkpoint_revert(&mut w.host, idx); // CALLEE restores
                    proof_assert!(w.host.user@[root@] != None);
                    w.mj.revert_frame(&mut w.host);           // early-return path
                    proof_assert!(forall<i: Int> 0 <= i && i < s0.len()
                                  ==> w.host.snaps@[i] == h0[i]);
                    proof_assert!(w.host.user@[root@] != None);
                    proof_assert!(forall<i: Int> 0 <= i && i < p0.len()
                                  ==> w.mj.pending@[i] == p0[i]);
                    proof_assert!(w.mj.pending@.len() == p0.len());
                    proof_assert!(forall<i: Int> 0 <= i && i < f0.len()
                                  ==> w.mj.failed@[i] == f0[i]);
                    if *catch {
                        serve_t(w, k, root, fuel - 1)
                    } else {
                        Outcome::Reverted
                    }
                }
                Outcome::Aborted => {
                    proof_assert!(false);
                    Outcome::Aborted
                }
            }
        }
        ProgT::Crac(body, catch, k) => {
            let n0 = snapshot!(w.mj.next_receipt_seq@);
            proof_assert!(lemma_emits_nonneg(body, fuel@ - 1); true);
            proof_assert!(lemma_emits_nonneg(k, fuel@ - 1); true);
            proof_assert!(lemma_aoff_len(body, fuel@ - 1, w.mj.next_receipt_seq@); true);
            proof_assert!(lemma_aoff_len(
                k, fuel@ - 1,
                w.mj.next_receipt_seq@ + pure_emits(body, fuel@ - 1)); true);
            let s0 = snapshot!(w.mj.snapshots@);
            let h0 = snapshot!(w.host.snaps@);
            let p0 = snapshot!(w.mj.pending@);
            let f0 = snapshot!(w.mj.failed@);
            // prod frame protocol (US-1/J-COMPOSE pattern):
            w.mj.push_external_checkpoint();
            let _slot = w.mj.checkpoint(&mut w.host, root);
            proof_assert!(match pure_outcome(body, fuel@ - 1) {
                Outcome::Applied =>
                    pure_emits(p, fuel@)
                        == pure_emits(body, fuel@ - 1) + pure_emits(k, fuel@ - 1)
                    && pure_pending(p, fuel@)
                        == pure_pending(body, fuel@ - 1) + pure_pending(k, fuel@ - 1)
                    && aoff(p, fuel@, *n0)
                        == aoff(body, fuel@ - 1, *n0)
                            .concat(aoff(k, fuel@ - 1, *n0 + pure_emits(body, fuel@ - 1))),
                Outcome::Reverted =>
                    pure_emits(p, fuel@)
                        == pure_emits(body, fuel@ - 1)
                            + if *catch { pure_emits(k, fuel@ - 1) } else { 0 }
                    && pure_pending(p, fuel@)
                        == if *catch { pure_pending(k, fuel@ - 1) } else { 0 }
                    && aoff(p, fuel@, *n0)
                        == if *catch {
                            aoff(k, fuel@ - 1, *n0 + pure_emits(body, fuel@ - 1))
                        } else { Seq::empty() },
                Outcome::Aborted => true,
            });
            proof_assert!(w.mj.external_checkpoints@[w.mj.external_checkpoints@.len() - 1]
                          .snapshot_watermark@ == s0.len());
            proof_assert!(w.mj.external_checkpoints@[w.mj.external_checkpoints@.len() - 1]
                          .receipt_count@ == p0.len());
            proof_assert!(w.mj.snapshots@[s0.len()].from == root);
            proof_assert!(forall<i: Int> 0 <= i && i < s0.len()
                          ==> w.host.snaps@[i] == h0[i]);
            let r = serve_t(w, body, root, fuel - 1);
            proof_assert!(forall<i: Int> 0 <= i && i < s0.len()
                          ==> w.host.snaps@[i] == h0[i]);
            proof_assert!(w.mj.external_checkpoints@[w.mj.external_checkpoints@.len() - 1]
                          .snapshot_watermark@ == s0.len());
            proof_assert!(w.mj.external_checkpoints@[w.mj.external_checkpoints@.len() - 1]
                          .receipt_count@ == p0.len());
            match r {
                Outcome::Applied => {
                    w.mj.commit_frame(&mut w.host);
                    proof_assert!(forall<i: Int> 0 <= i && i < s0.len()
                                  ==> w.host.snaps@[i] == h0[i]);
                    proof_assert!(w.host.user@[root@] != None);
                    proof_assert!(forall<i: Int> 0 <= i && i < p0.len()
                                  ==> w.mj.pending@[i] == p0[i]);
                    proof_assert!(forall<i: Int> 0 <= i && i < f0.len()
                                  ==> w.mj.failed@[i] == f0[i]);
                    // hop A (headroom-guarded): the body's suffix, in the
                    // post-commit state — body content-IH + commit equality.
                    proof_assert!(*n0 + pure_emits(p, fuel@) <= u64::MAX@
                        ==> forall<i: Int>
                            0 <= i && i < pure_pending(body, fuel@ - 1)
                            ==> w.mj.pending@[p0.len() + i].seq@
                                == aoff(body, fuel@ - 1, *n0)[i]);
                    proof_assert!(*n0 + pure_emits(p, fuel@) <= u64::MAX@
                        ==> w.mj.pending@.len()
                            == p0.len() + pure_pending(body, fuel@ - 1)
                            && w.mj.next_receipt_seq@
                                == *n0 + pure_emits(body, fuel@ - 1));
                    let r2 = serve_t(w, k, root, fuel - 1);
                    proof_assert!(lemma_concat_ix(
                        aoff(body, fuel@ - 1, *n0),
                        aoff(k, fuel@ - 1, *n0 + pure_emits(body, fuel@ - 1))); true);
                    // hops A'/B/C (headroom-guarded): body suffix lifted
                    // through k's prefix preservation; k suffix re-based;
                    // combination through the concat instances.
                    proof_assert!(*n0 + pure_emits(p, fuel@) <= u64::MAX@
                        ==> forall<i: Int>
                            0 <= i && i < pure_pending(body, fuel@ - 1)
                            ==> w.mj.pending@[p0.len() + i].seq@
                                == aoff(body, fuel@ - 1, *n0)[i]);
                    proof_assert!(*n0 + pure_emits(p, fuel@) <= u64::MAX@
                        ==> forall<i: Int>
                            0 <= i && i < pure_pending(k, fuel@ - 1)
                            ==> w.mj.pending@[p0.len() + pure_pending(body, fuel@ - 1) + i].seq@
                                == aoff(k, fuel@ - 1, *n0 + pure_emits(body, fuel@ - 1))[i]);
                    proof_assert!(*n0 + pure_emits(p, fuel@) <= u64::MAX@
                        ==> forall<i: Int>
                            0 <= i && i < pure_pending(p, fuel@)
                            ==> w.mj.pending@[p0.len() + i].seq@
                                == aoff(p, fuel@, *n0)[i]);
                    r2
                }
                Outcome::Reverted => {
                    proof_assert!(w.mj.snapshots@[s0.len()].from == root);
                    proof_assert!(w.mj.external_checkpoints@.len() > 0);
                    proof_assert!(opt_view(w.host.snaps@[s0.len()]) != None);
                    proof_assert!(w.mj.snapshots@.len() > s0.len());
                    w.mj.revert_frame(&mut w.host);
                    proof_assert!(forall<i: Int> 0 <= i && i < s0.len()
                                  ==> w.host.snaps@[i] == h0[i]);
                    proof_assert!(w.host.user@[root@] != None);
                    proof_assert!(w.mj.pending@.len() == p0.len());
                    proof_assert!(forall<i: Int> 0 <= i && i < p0.len()
                                  ==> w.mj.pending@[i] == p0[i]);
                    proof_assert!(forall<i: Int> 0 <= i && i < f0.len()
                                  ==> w.mj.failed@[i] == f0[i]);
                    if *catch {
                        serve_t(w, k, root, fuel - 1)
                    } else {
                        Outcome::Reverted
                    }
                }
                Outcome::Aborted => {
                    proof_assert!(false);
                    Outcome::Aborted
                }
            }
        }
    }
}

/// **ATOM-1 on the REAL twin (S2-full)** — a caught failing crossing,
/// driven by the recopied `michelson_journal.rs` frame machinery,
/// restores the world subtree byte-for-byte and the caller's pending
/// receipts exactly; failed receipts are immune. For ANY callee program,
/// any journal/store state, any fuel.
#[check(terminates)]
#[requires(inv_j(w.mj) && linked(w.mj, w.host))]
#[requires(root@ < w.host.user@.len())]
#[requires(w.host.user@[root@] != None)]
#[ensures(inv_j((^w).mj) && linked((^w).mj, (^w).host))]
#[ensures(match result {
    Outcome::Reverted =>
        opt_view((^w).host.user@[root@]) == opt_view(w.host.user@[root@])
        && (^w).mj.pending@ == w.mj.pending@
        && (^w).mj.failed@.len() >= w.mj.failed@.len()
        && (forall<i: Int> 0 <= i && i < w.mj.failed@.len()
            ==> (^w).mj.failed@[i] == w.mj.failed@[i]),
    Outcome::Applied => true,
    Outcome::Aborted => false,
})]
#[ensures((^w).mj.external_checkpoints@.len() == w.mj.external_checkpoints@.len())]
pub fn theorem_atom1_twin_catch_restores(
    w: &mut WorldT,
    body: &ProgT,
    root: usize,
    fuel: u64,
) -> Outcome {
    let sv = snapshot!(opt_view(w.host.user@[root@]));
    let sp = snapshot!(w.mj.pending@);
    w.mj.push_external_checkpoint();
    let _slot = w.mj.checkpoint(&mut w.host, root);
    let r = serve_t(w, body, root, fuel);
    match r {
        Outcome::Applied => {
            w.mj.commit_frame(&mut w.host);
            Outcome::Applied
        }
        Outcome::Reverted => {
            w.mj.revert_frame(&mut w.host);
            proof_assert!(opt_view(w.host.user@[root@]) == *sv);
            proof_assert!(w.mj.pending@.ext_eq(*sp));
            Outcome::Reverted
        }
        Outcome::Aborted => {
            proof_assert!(false);
            Outcome::Aborted
        }
    }
}

/// (c)-step-1 — outcome determinism. The outcome of `serve_t` on the
/// EmitMich-free fragment is a pure function of (program, fuel) alone:
/// no journal/store state influences control flow. (EmitMich excluded:
/// its MAX guard reads `next_receipt_seq` — covered when the lockstep
/// lemma lands, M3b.)
#[logic]
#[variant(fuel)]
pub fn pure_outcome(p: &ProgT, fuel: Int) -> Outcome {
    if fuel <= 0 {
        Outcome::Reverted
    } else {
        match p {
            ProgT::Done => Outcome::Applied,
            ProgT::FailWith => Outcome::Reverted,
            ProgT::WriteMich(_, k) => pure_outcome(k, fuel - 1),
            ProgT::EmitMich(k) => pure_outcome(k, fuel - 1),
            ProgT::Crac(body, catch, k) => match pure_outcome(body, fuel - 1) {
                Outcome::Applied => pure_outcome(k, fuel - 1),
                Outcome::Reverted => {
                    if *catch { pure_outcome(k, fuel - 1) } else { Outcome::Reverted }
                }
                Outcome::Aborted => Outcome::Aborted,
            },
            ProgT::CracProd(body, catch, k) => match pure_outcome(body, fuel - 1) {
                Outcome::Applied => pure_outcome(k, fuel - 1),
                Outcome::Reverted => {
                    if *catch { pure_outcome(k, fuel - 1) } else { Outcome::Reverted }
                }
                Outcome::Aborted => Outcome::Aborted,
            },
        }
    }
}

/// No-emission fragment within `fuel` steps: the MAX guard never fires,
/// so outcome equals the pure function. Fuel-indexed (ProgT trees have no
/// structural well-founded order in Creusot), mirroring `serve_t`'s
/// consumption exactly: body and continuation each get fuel-1.
#[logic]
#[variant(fuel)]
pub fn emit_free(p: &ProgT, fuel: Int) -> bool {
    if fuel <= 0 {
        true
    } else {
        match p {
            ProgT::Done | ProgT::FailWith => true,
            ProgT::WriteMich(_, k) => emit_free(k, fuel - 1),
            ProgT::EmitMich(_) => false,
            ProgT::Crac(body, _, k) => emit_free(body, fuel - 1) && emit_free(k, fuel - 1),
            ProgT::CracProd(body, _, k) => emit_free(body, fuel - 1) && emit_free(k, fuel - 1),
        }
    }
}

/// The durable effect on the root subtree as a PURE function of
/// (program, fuel): `None` = the view is left as found, `Some(n)` = the
/// view ends as the one-byte payload `n`. Mirrors `serve_t`'s branching
/// (commit keeps the body's writes; a caught revert undoes them).
#[logic]
#[variant(fuel)]
pub fn pure_write(p: &ProgT, fuel: Int) -> Option<Int> {
    pearlite! {
    if fuel <= 0 {
        None
    } else {
        match p {
            ProgT::Done | ProgT::FailWith => None,
            ProgT::WriteMich(x, k) => match pure_write(k, fuel - 1) {
                None => Some(x@ % 256),
                s => s,
            },
            ProgT::EmitMich(k) => pure_write(k, fuel - 1),
            ProgT::Crac(body, catch, k) => match pure_outcome(body, fuel - 1) {
                Outcome::Applied => match pure_write(k, fuel - 1) {
                    None => pure_write(body, fuel - 1),
                    s => s,
                },
                Outcome::Reverted => {
                    if *catch { pure_write(k, fuel - 1) } else { None }
                }
                Outcome::Aborted => None,
            },
            ProgT::CracProd(body, catch, k) => match pure_outcome(body, fuel - 1) {
                Outcome::Applied => match pure_write(k, fuel - 1) {
                    None => pure_write(body, fuel - 1),
                    s => s,
                },
                Outcome::Reverted => {
                    if *catch { pure_write(k, fuel - 1) } else { None }
                }
                Outcome::Aborted => None,
            },
        }
    }
    }
}

/// Receipt seqs CONSUMED by a run (as if the MAX guard never fires) —
/// a pure function of (program, fuel). A reverted body still counts:
/// `next_receipt_seq` is monotone across reverts by design (receipt
/// uniqueness), only `pending` is truncated.
#[logic]
#[variant(fuel)]
pub fn pure_emits(p: &ProgT, fuel: Int) -> Int {
    pearlite! {
    if fuel <= 0 { 0 } else {
        match p {
            ProgT::Done | ProgT::FailWith => 0,
            ProgT::WriteMich(_, k) => pure_emits(k, fuel - 1),
            ProgT::EmitMich(k) => 1 + pure_emits(k, fuel - 1),
            ProgT::Crac(body, catch, k) => match pure_outcome(body, fuel - 1) {
                Outcome::Applied => pure_emits(body, fuel - 1) + pure_emits(k, fuel - 1),
                Outcome::Reverted => pure_emits(body, fuel - 1)
                    + if *catch { pure_emits(k, fuel - 1) } else { 0 },
                Outcome::Aborted => pure_emits(body, fuel - 1),
            },
            ProgT::CracProd(body, catch, k) => match pure_outcome(body, fuel - 1) {
                Outcome::Applied => pure_emits(body, fuel - 1) + pure_emits(k, fuel - 1),
                Outcome::Reverted => pure_emits(body, fuel - 1)
                    + if *catch { pure_emits(k, fuel - 1) } else { 0 },
                Outcome::Aborted => pure_emits(body, fuel - 1),
            },
        }
    }
    }
}

/// Receipts SURVIVING in `pending` — emissions inside a reverted frame
/// are migrated out (`revert_frame` truncates to the checkpoint count).
#[logic]
#[variant(fuel)]
pub fn pure_pending(p: &ProgT, fuel: Int) -> Int {
    pearlite! {
    if fuel <= 0 { 0 } else {
        match p {
            ProgT::Done | ProgT::FailWith => 0,
            ProgT::WriteMich(_, k) => pure_pending(k, fuel - 1),
            ProgT::EmitMich(k) => 1 + pure_pending(k, fuel - 1),
            ProgT::Crac(body, catch, k) => match pure_outcome(body, fuel - 1) {
                Outcome::Applied => pure_pending(body, fuel - 1) + pure_pending(k, fuel - 1),
                Outcome::Reverted => if *catch { pure_pending(k, fuel - 1) } else { 0 },
                Outcome::Aborted => 0,
            },
            ProgT::CracProd(body, catch, k) => match pure_outcome(body, fuel - 1) {
                Outcome::Applied => pure_pending(body, fuel - 1) + pure_pending(k, fuel - 1),
                Outcome::Reverted => if *catch { pure_pending(k, fuel - 1) } else { 0 },
                Outcome::Aborted => 0,
            },
        }
    }
    }
}

/// Seq consumption is non-negative (SMT cannot induct).
#[logic]
#[variant(fuel)]
#[ensures(pure_emits(p, fuel) >= 0)]
pub fn lemma_emits_nonneg(p: &ProgT, fuel: Int) {
    pearlite! {
    if fuel <= 0 { } else {
        match p {
            ProgT::Done | ProgT::FailWith => {},
            ProgT::WriteMich(_, k) => lemma_emits_nonneg(k, fuel - 1),
            ProgT::EmitMich(k) => lemma_emits_nonneg(k, fuel - 1),
            ProgT::Crac(body, _, k) => {
                lemma_emits_nonneg(body, fuel - 1);
                lemma_emits_nonneg(k, fuel - 1)
            },
            ProgT::CracProd(body, _, k) => {
                lemma_emits_nonneg(body, fuel - 1);
                lemma_emits_nonneg(k, fuel - 1)
            },
        }
    }
    }
}

/// ABSOLUTE seq values of the surviving pending receipts, in push
/// order, when the run starts at `next_receipt_seq = start`. Mirrors
/// `pure_pending`'s recursion; bases thread by `pure_emits` (a reverted
/// body's consumption shifts the continuation's seqs — the audit residue
/// ATOM-8 quantifies).
#[logic]
#[variant(fuel)]
pub fn aoff(p: &ProgT, fuel: Int, start: Int) -> Seq<Int> {
    pearlite! {
    if fuel <= 0 { Seq::empty() } else {
        match p {
            ProgT::Done | ProgT::FailWith => Seq::empty(),
            ProgT::WriteMich(_, k) => aoff(k, fuel - 1, start),
            ProgT::EmitMich(k) => Seq::singleton(start).concat(aoff(k, fuel - 1, start + 1)),
            ProgT::Crac(body, catch, k) => match pure_outcome(body, fuel - 1) {
                Outcome::Applied => aoff(body, fuel - 1, start)
                    .concat(aoff(k, fuel - 1, start + pure_emits(body, fuel - 1))),
                Outcome::Reverted => {
                    if *catch { aoff(k, fuel - 1, start + pure_emits(body, fuel - 1)) }
                    else { Seq::empty() }
                }
                Outcome::Aborted => Seq::empty(),
            },
            ProgT::CracProd(body, catch, k) => match pure_outcome(body, fuel - 1) {
                Outcome::Applied => aoff(body, fuel - 1, start)
                    .concat(aoff(k, fuel - 1, start + pure_emits(body, fuel - 1))),
                Outcome::Reverted => {
                    if *catch { aoff(k, fuel - 1, start + pure_emits(body, fuel - 1)) }
                    else { Seq::empty() }
                }
                Outcome::Aborted => Seq::empty(),
            },
        }
    }
    }
}

/// Concat indexing instances (trigger helper — Seq axioms carry it).
/// The subtraction form is the one goals match directly (the solver
/// does not synthesize `i = a.len() + j` witnesses reliably).
#[logic]
#[ensures(a.concat(b).len() == a.len() + b.len())]
#[ensures(forall<i: Int> 0 <= i && i < a.len() ==> a.concat(b)[i] == a[i])]
#[ensures(forall<i: Int> 0 <= i && i < b.len() ==> a.concat(b)[a.len() + i] == b[i])]
#[ensures(forall<i: Int> a.len() <= i && i < a.len() + b.len()
          ==> a.concat(b)[i] == b[i - a.len()])]
pub fn lemma_concat_ix(a: Seq<Int>, b: Seq<Int>) {
    let _ = (a, b);
}

/// Singleton indexing (same trigger-helper role).
#[logic]
#[ensures(Seq::singleton(x).len() == 1)]
#[ensures(Seq::singleton(x)[0] == x)]
pub fn lemma_singleton_ix(x: Int) {
    let _ = x;
}

/// `aoff` has exactly `pure_pending` entries.
#[logic]
#[variant(fuel)]
#[ensures(aoff(p, fuel, start).len() == pure_pending(p, fuel))]
pub fn lemma_aoff_len(p: &ProgT, fuel: Int, start: Int) {
    pearlite! {
    if fuel <= 0 { } else {
        match p {
            ProgT::Done | ProgT::FailWith => {},
            ProgT::WriteMich(_, k) => lemma_aoff_len(k, fuel - 1, start),
            ProgT::EmitMich(k) => lemma_aoff_len(k, fuel - 1, start + 1),
            ProgT::Crac(body, _, k) => {
                lemma_aoff_len(body, fuel - 1, start);
                lemma_aoff_len(k, fuel - 1, start + pure_emits(body, fuel - 1))
            },
            ProgT::CracProd(body, _, k) => {
                lemma_aoff_len(body, fuel - 1, start);
                lemma_aoff_len(k, fuel - 1, start + pure_emits(body, fuel - 1))
            },
        }
    }
    }
}

/// Base shift: the absolute seqs are the base-0 offsets translated by
/// `start` — the bridge the two-run offset theorem rests on.
#[logic]
#[variant(fuel)]
#[ensures(aoff(p, fuel, start).len() == aoff(p, fuel, 0).len())]
#[ensures(forall<i: Int> 0 <= i && i < aoff(p, fuel, 0).len()
          ==> aoff(p, fuel, start)[i] == start + aoff(p, fuel, 0)[i])]
pub fn lemma_aoff_shift(p: &ProgT, fuel: Int, start: Int) {
    pearlite! {
    if fuel <= 0 { } else {
        match p {
            ProgT::Done | ProgT::FailWith => {},
            ProgT::WriteMich(_, k) => lemma_aoff_shift(k, fuel - 1, start),
            ProgT::EmitMich(k) => {
                lemma_aoff_shift(k, fuel - 1, start + 1);
                lemma_aoff_shift(k, fuel - 1, 1);
                lemma_singleton_ix(start);
                lemma_singleton_ix(0);
                lemma_concat_ix(Seq::singleton(start), aoff(k, fuel - 1, start + 1));
                lemma_concat_ix(Seq::singleton(0), aoff(k, fuel - 1, 1))
            },
            ProgT::Crac(body, _, k) => match pure_outcome(body, fuel - 1) {
                Outcome::Applied => {
                    lemma_aoff_shift(body, fuel - 1, start);
                    lemma_aoff_shift(k, fuel - 1, start + pure_emits(body, fuel - 1));
                    lemma_aoff_shift(k, fuel - 1, pure_emits(body, fuel - 1));
                    lemma_concat_ix(aoff(body, fuel - 1, start),
                                    aoff(k, fuel - 1, start + pure_emits(body, fuel - 1)));
                    lemma_concat_ix(aoff(body, fuel - 1, 0),
                                    aoff(k, fuel - 1, pure_emits(body, fuel - 1)))
                }
                Outcome::Reverted => {
                    lemma_aoff_shift(k, fuel - 1, start + pure_emits(body, fuel - 1));
                    lemma_aoff_shift(k, fuel - 1, pure_emits(body, fuel - 1))
                }
                Outcome::Aborted => {}
            },
            ProgT::CracProd(body, _, k) => match pure_outcome(body, fuel - 1) {
                Outcome::Applied => {
                    lemma_aoff_shift(body, fuel - 1, start);
                    lemma_aoff_shift(k, fuel - 1, start + pure_emits(body, fuel - 1));
                    lemma_aoff_shift(k, fuel - 1, pure_emits(body, fuel - 1));
                    lemma_concat_ix(aoff(body, fuel - 1, start),
                                    aoff(k, fuel - 1, start + pure_emits(body, fuel - 1)));
                    lemma_concat_ix(aoff(body, fuel - 1, 0),
                                    aoff(k, fuel - 1, pure_emits(body, fuel - 1)))
                }
                Outcome::Reverted => {
                    lemma_aoff_shift(k, fuel - 1, start + pure_emits(body, fuel - 1));
                    lemma_aoff_shift(k, fuel - 1, pure_emits(body, fuel - 1))
                }
                Outcome::Aborted => {}
            },
        }
    }
    }
}

/// The final root view matches the pure effect spec.
#[logic]
pub fn view_matches(spec: Option<Int>, v0: Option<Seq<u8>>, vf: Option<Seq<u8>>) -> bool {
    pearlite! {
    match spec {
        None => vf == v0,
        Some(n) => match vf {
            Some(s) => s.len() == 1 && s[0]@ == n,
            None => false,
        },
    }
    }
}

/// **ATOM-5 — outcome independence (c, step 1).** On the emission-free
/// fragment, `serve_t`'s OUTCOME is a pure function of (program, fuel)
/// alone: control flow never reads journal or store state. Two arbitrary
/// worlds — e.g. one where a caught CRAC failure just happened and one
/// where it never ran — drive the same program to the same outcome.
/// (EmitMich excluded: its u64::MAX guard reads `next_receipt_seq`;
/// unreachable in practice, A4. State-effect independence = M3b.)
#[check(terminates)]
#[requires(inv_j(w1.mj) && linked(w1.mj, w1.host))]
#[requires(root1@ < w1.host.user@.len() && w1.host.user@[root1@] != None)]
#[requires(inv_j(w2.mj) && linked(w2.mj, w2.host))]
#[requires(root2@ < w2.host.user@.len() && w2.host.user@[root2@] != None)]
#[requires(emit_free(p, fuel@))]
#[ensures(result.0 == result.1)]
pub fn theorem_atom5_outcome_independent(
    w1: &mut WorldT,
    w2: &mut WorldT,
    p: &ProgT,
    root1: usize,
    root2: usize,
    fuel: u64,
) -> (Outcome, Outcome) {
    let r1 = serve_t(w1, p, root1, fuel);
    let r2 = serve_t(w2, p, root2, fuel);
    (r1, r2)
}

/// **ATOM-6 — state-effect independence (c, step 2, durable half).** On
/// the emission-free fragment, two worlds whose root subtrees START
/// equal — e.g. one right after a caught CRAC failure (ATOM-1: restored
/// byte-for-byte) and one where the crossing never ran — END with EQUAL
/// root subtrees and equal outcomes after the same program: the caller's
/// durable effects are independent of the erased failure. With ATOM-5
/// this discharges the durable-store half of ATOM-1's independence
/// clause; the receipt half (seq-tag offsets) remains M3b.
#[check(terminates)]
#[requires(inv_j(w1.mj) && linked(w1.mj, w1.host))]
#[requires(root1@ < w1.host.user@.len() && w1.host.user@[root1@] != None)]
#[requires(inv_j(w2.mj) && linked(w2.mj, w2.host))]
#[requires(root2@ < w2.host.user@.len() && w2.host.user@[root2@] != None)]
#[requires(emit_free(p, fuel@))]
#[requires(opt_view(w1.host.user@[root1@]) == opt_view(w2.host.user@[root2@]))]
#[ensures(result.0 == result.1)]
#[ensures(opt_view((^w1).host.user@[root1@]) == opt_view((^w2).host.user@[root2@]))]
pub fn theorem_atom6_state_independent(
    w1: &mut WorldT,
    w2: &mut WorldT,
    p: &ProgT,
    root1: usize,
    root2: usize,
    fuel: u64,
) -> (Outcome, Outcome) {
    let v0 = snapshot!(opt_view(w1.host.user@[root1@]));
    let r1 = serve_t(w1, p, root1, fuel);
    let r2 = serve_t(w2, p, root2, fuel);
    proof_assert!(view_matches(pure_write(p, fuel@), *v0, opt_view(w1.host.user@[root1@])));
    proof_assert!(view_matches(pure_write(p, fuel@), *v0, opt_view(w2.host.user@[root2@])));
    proof_assert!(match (opt_view(w1.host.user@[root1@]), opt_view(w2.host.user@[root2@])) {
        (Some(a), Some(b)) => a.ext_eq(b),
        (None, None) => true,
        _ => false,
    });
    (r1, r2)
}

/// **ATOM-7 — receipt-count independence (c, step 3).** Under seq
/// headroom (each world's `next_receipt_seq` plus the program's seq
/// consumption fits in u64 — guaranteed in practice by A4), the receipt
/// DIMENSION of a run is independent of the surrounding state too: two
/// arbitrary worlds running the same program consume the SAME number of
/// seqs and grow `pending` by the SAME count — for ALL programs,
/// emissions included. What may still differ between the two runs is
/// the absolute seq VALUES on the new pending receipts (offset by each
/// world's starting `next_receipt_seq`) — the content half is M3b's
/// remaining step.
#[check(terminates)]
#[requires(inv_j(w1.mj) && linked(w1.mj, w1.host))]
#[requires(root1@ < w1.host.user@.len() && w1.host.user@[root1@] != None)]
#[requires(inv_j(w2.mj) && linked(w2.mj, w2.host))]
#[requires(root2@ < w2.host.user@.len() && w2.host.user@[root2@] != None)]
#[requires(w1.mj.next_receipt_seq@ + pure_emits(p, fuel@) <= u64::MAX@)]
#[requires(w2.mj.next_receipt_seq@ + pure_emits(p, fuel@) <= u64::MAX@)]
#[ensures(result.0 == result.1)]
#[ensures((^w1).mj.next_receipt_seq@ - w1.mj.next_receipt_seq@
          == (^w2).mj.next_receipt_seq@ - w2.mj.next_receipt_seq@)]
#[ensures((^w1).mj.pending@.len() - w1.mj.pending@.len()
          == (^w2).mj.pending@.len() - w2.mj.pending@.len())]
pub fn theorem_atom7_receipt_count_independent(
    w1: &mut WorldT,
    w2: &mut WorldT,
    p: &ProgT,
    root1: usize,
    root2: usize,
    fuel: u64,
) -> (Outcome, Outcome) {
    let r1 = serve_t(w1, p, root1, fuel);
    let r2 = serve_t(w2, p, root2, fuel);
    (r1, r2)
}

/// **ATOM-8 — receipt-content independence up to the seq offset (c,
/// final step).** Under seq headroom, the i-th NEW pending receipt of
/// two runs of the same program carries the same seq RELATIVE to each
/// world's starting `next_receipt_seq`: `seq − start` is a pure
/// function of (program, fuel, i). This is the exact, machine-checked
/// form of "pending suffixes equal up to a constant per-world offset" —
/// closing ATOM-1's independence clause (c) at the model level: after a
/// caught CRAC failure, the caller's subsequent receipts differ from
/// the never-ran world ONLY by the failed frame's seq consumption.
#[check(terminates)]
#[requires(inv_j(w1.mj) && linked(w1.mj, w1.host))]
#[requires(root1@ < w1.host.user@.len() && w1.host.user@[root1@] != None)]
#[requires(inv_j(w2.mj) && linked(w2.mj, w2.host))]
#[requires(root2@ < w2.host.user@.len() && w2.host.user@[root2@] != None)]
#[requires(w1.mj.next_receipt_seq@ + pure_emits(p, fuel@) <= u64::MAX@)]
#[requires(w2.mj.next_receipt_seq@ + pure_emits(p, fuel@) <= u64::MAX@)]
#[ensures(result.0 == result.1)]
#[ensures((^w1).mj.pending@.len() - w1.mj.pending@.len()
          == (^w2).mj.pending@.len() - w2.mj.pending@.len())]
#[ensures(forall<i: Int> 0 <= i && i < pure_pending(p, fuel@)
          ==> (^w1).mj.pending@[w1.mj.pending@.len() + i].seq@
                  - w1.mj.next_receipt_seq@
              == (^w2).mj.pending@[w2.mj.pending@.len() + i].seq@
                  - w2.mj.next_receipt_seq@)]
pub fn theorem_atom8_receipt_offset_independent(
    w1: &mut WorldT,
    w2: &mut WorldT,
    p: &ProgT,
    root1: usize,
    root2: usize,
    fuel: u64,
) -> (Outcome, Outcome) {
    let s1 = snapshot!(w1.mj.next_receipt_seq@);
    let s2 = snapshot!(w2.mj.next_receipt_seq@);
    let r1 = serve_t(w1, p, root1, fuel);
    let r2 = serve_t(w2, p, root2, fuel);
    proof_assert!(lemma_aoff_len(p, fuel@, *s1); true);
    proof_assert!(lemma_aoff_len(p, fuel@, *s2); true);
    proof_assert!(lemma_aoff_shift(p, fuel@, *s1); true);
    proof_assert!(lemma_aoff_shift(p, fuel@, *s2); true);
    (r1, r2)
}
