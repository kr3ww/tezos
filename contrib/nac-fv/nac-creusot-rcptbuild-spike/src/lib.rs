//! NAC RCPT-VAL — ∀-theorems on a model of the CRAC receipt BUILDERS.
//!
//! Recopy of the assembly of
//! `etherlink/kernel_latest/tezosx-tezos-runtime/src/lib.rs` at
//! 92c762837e:
//!  - `build_crac_receipt` (`:197-340`): combines, in execution order,
//!    `[CRAC event, ...pre_transfer_internals, alias(E_1)→target,
//!    ...further internal ops]` (comment `:210-212`); the event is
//!    emitted only when `crac_id` is `Some` (`:225`), Applied with 0
//!    milligas (`:269-271`); the synthetic transfer carries the input
//!    `amount` and is Applied (`:277-287`); the TOP-LEVEL amount is
//!    ZEROED (`:313-317` — "real amount is on the internal op, so we
//!    zero it"), top-level result Applied (`:295`,
//!    `crac_top_level_applied_result`, `:97-99`).
//!  - `build_failed_crac_receipt` (`:350-488`, RFC Example 4): same
//!    list shape; the event is BackTracked (`:414`), the synthetic
//!    transfer is Failed but still carries the input amount
//!    (`:427-440`), the top-level result is Failed (`:446`) with the
//!    amount header zeroed (`:467`). `pre_transfer_internals` KEEP
//!    their applied status (`:367-369`) and `internal_receipts` pass
//!    through unchanged — backtracking of would-be-applied execution
//!    internals happens UPSTREAM (`tezos_execution`'s
//!    `transform_result_backtrack`), not in this builder.
//!
//! What this spike proves, ∀ inputs:
//!  - `theorem_rb_layout`: the built internal-op list is EXACTLY
//!    `[event?] ++ pre_transfer ++ [main_transfer(amount)] ++ rest` —
//!    lengths and positions (event at 0 when present; main transfer at
//!    evix + |pre_transfer|).
//!  - `theorem_rb_amount_convention`: the main transfer carries exactly
//!    the crossing's input amount regardless of the internals (the
//!    class-(i) convention: first-crossing value, never an aggregate)
//!    — and the top-level header amount is 0, not the input.
//!  - `theorem_rb_durable_independence`: the durable delta (sum over
//!    APPLIED internal transfer legs) of the success receipt is
//!    `amount + delta(pre) + delta(rest)` — computed entirely from the
//!    legs; the top-level header field (which is 0) never enters it.
//!    `theorem_rb_header_label` states the anti-promise pointwise: two
//!    receipts with equal internals have equal durable deltas whatever
//!    their headers.
//!  - `theorem_rb_failed_backtracks`: the failed builder's OWN
//!    contributions (BackTracked event, Failed main transfer) add 0 to
//!    the durable delta — `delta = delta(pre) + delta(rest)`, the
//!    `amount` argument absent; if the caller-passed internals carry no
//!    applied transfer leg, the failed receipt's durable delta is 0.
#![cfg_attr(not(creusot), allow(unused))]
use creusot_std::logic::{Int, Seq};
use creusot_std::prelude::*;

/// Internal-op status (prod: `ContentResult` — Applied / Failed /
/// BackTracked / Skipped). No derives — the campaign's DeepModel trap.
pub enum Stat {
    Applied,
    Failed,
    BackTracked,
    Skipped,
}

/// Internal operation (prod: `InternalOperationSum`), payloads
/// collapsed to the durable-delta-relevant data: only Transfer carries
/// an amount; Event and Origination cover the non-transfer kinds
/// (payload, sender, nonce, parameters all collapsed — nonces are
/// renumbered block-wide from list POSITION anyway, prod `:218-221`).
pub enum IOp {
    Event(Stat),
    Origination(Stat),
    Transfer(u64, Stat),
}

/// The receipt, collapsed to the fields RCPT-VAL is about: the
/// top-level header amount (prod `ManagerOperation.operation.amount`,
/// `:317`/`:467`), the top-level status (prod `OperationResult.result`,
/// `:295`/`:446`), and the internal-op list (prod
/// `internal_operation_results`, `:296`/`:449`).
pub struct Receipt {
    pub top_amount: u64,
    pub top_applied: bool,
    pub internals: Vec<IOp>,
}

/// 1 if the CRAC event is present (prod: `crac_id.is_some()`), else 0.
#[logic]
pub fn evix(has_event: bool) -> Int {
    pearlite! { if has_event { 1 } else { 0 } }
}

/// Durable contribution of one internal op: its amount if it is an
/// APPLIED transfer leg, else 0 (Failed / BackTracked / Skipped legs
/// and non-transfer kinds move no durable balance).
#[logic]
pub fn leg(op: IOp) -> Int {
    pearlite! {
        match op {
            IOp::Transfer(a, st) => match st {
                Stat::Applied => a@,
                _ => 0,
            },
            _ => 0,
        }
    }
}

/// Sum of `leg` over `s[lo..hi)`.
#[logic]
#[variant(hi - lo)]
pub fn delta_range(s: Seq<IOp>, lo: Int, hi: Int) -> Int {
    pearlite! {
        if hi <= lo { 0 } else { delta_range(s, lo, hi - 1) + leg(s[hi - 1]) }
    }
}

/// Durable delta of an internal-op list: the reconciliation a balance
/// auditor performs — sum the APPLIED transfer legs. By construction
/// this reads ONLY the legs; no header field is an input.
#[logic]
pub fn durable_delta(s: Seq<IOp>) -> Int {
    pearlite! { delta_range(s, 0, s.len()) }
}

/// Splitting lemma: `delta_range` over `[lo, hi)` splits at any `mid`.
#[logic]
#[variant(hi - mid)]
#[requires(lo <= mid && mid <= hi)]
#[ensures(delta_range(s, lo, hi) == delta_range(s, lo, mid) + delta_range(s, mid, hi))]
pub fn lemma_split(s: Seq<IOp>, lo: Int, mid: Int, hi: Int) {
    pearlite! {
        if mid < hi {
            lemma_split(s, lo, mid, hi - 1)
        }
    }
}

/// Congruence lemma: pointwise-equal windows have equal deltas.
#[logic]
#[variant(n)]
#[requires(0 <= n)]
#[requires(forall<i: Int> 0 <= i && i < n ==> s[slo + i] == t[tlo + i])]
#[ensures(delta_range(s, slo, slo + n) == delta_range(t, tlo, tlo + n))]
pub fn lemma_congr(s: Seq<IOp>, slo: Int, t: Seq<IOp>, tlo: Int, n: Int) {
    pearlite! {
        if n > 0 {
            lemma_congr(s, slo, t, tlo, n - 1)
        }
    }
}

/// Contract-carrying copy (no derives — campaign rule).
#[check(terminates)]
#[ensures(result == *s)]
pub fn copy_stat(s: &Stat) -> Stat {
    match s {
        Stat::Applied => Stat::Applied,
        Stat::Failed => Stat::Failed,
        Stat::BackTracked => Stat::BackTracked,
        Stat::Skipped => Stat::Skipped,
    }
}

/// Contract-carrying copy (no derives — campaign rule).
#[check(terminates)]
#[ensures(result == *x)]
pub fn copy_iop(x: &IOp) -> IOp {
    match x {
        IOp::Event(st) => IOp::Event(copy_stat(st)),
        IOp::Origination(st) => IOp::Origination(copy_stat(st)),
        IOp::Transfer(a, st) => IOp::Transfer(*a, copy_stat(st)),
    }
}

/// `all_internal.extend(...)` (prod `:275`/`:288`/`:423`/`:442`):
/// appends a copy of `src`, preserving existing elements pointwise.
#[check(terminates)]
#[ensures((^out)@.len() == out@.len() + src@.len())]
#[ensures(forall<i: Int> 0 <= i && i < out@.len() ==> (^out)@[i] == out@[i])]
#[ensures(forall<i: Int> 0 <= i && i < src@.len()
          ==> (^out)@[out@.len() + i] == src@[i])]
pub fn extend_copy(out: &mut Vec<IOp>, src: &Vec<IOp>) {
    let n0 = snapshot!(out@);
    let mut i: usize = 0;
    #[variant(src@.len() - i@)]
    #[invariant(i@ <= src@.len())]
    #[invariant(out@.len() == n0.len() + i@)]
    #[invariant(forall<k: Int> 0 <= k && k < n0.len() ==> out@[k] == n0[k])]
    #[invariant(forall<k: Int> 0 <= k && k < i@ ==> out@[n0.len() + k] == src@[k])]
    while i < src.len() {
        out.push(copy_iop(&src[i]));
        i += 1;
    }
}

/// `build_crac_receipt` (prod `:197-340`), assembly model. In
/// execution order (prod comment `:210-212`):
/// `[CRAC event (if crac_id), ...pre_transfer, alias(E_1)→target, ...rest]`.
/// The event is Applied (`:269`), the synthetic transfer is Applied and
/// carries the input `amount` (`:277-287`), the top-level header amount
/// is zeroed (`:313-317`) and the top-level status Applied (`:295`).
#[check(terminates)]
#[ensures(result.top_amount@ == 0)]
#[ensures(result.top_applied == true)]
#[ensures(result.internals@.len() == evix(has_event) + pre@.len() + 1 + rest@.len())]
#[ensures(has_event ==> result.internals@[0] == IOp::Event(Stat::Applied))]
#[ensures(forall<i: Int> 0 <= i && i < pre@.len()
          ==> result.internals@[evix(has_event) + i] == pre@[i])]
#[ensures(result.internals@[evix(has_event) + pre@.len()]
          == IOp::Transfer(amount, Stat::Applied))]
#[ensures(forall<i: Int> 0 <= i && i < rest@.len()
          ==> result.internals@[evix(has_event) + pre@.len() + 1 + i] == rest@[i])]
pub fn build_crac_receipt(
    amount: u64,
    has_event: bool,
    pre: &Vec<IOp>,
    rest: &Vec<IOp>,
) -> Receipt {
    // prod `:222`: `let mut all_internal = Vec::new();`
    let mut all_internal: Vec<IOp> = Vec::new();
    // prod `:225-273`: the synthetic CRAC event, first, Applied.
    if has_event {
        all_internal.push(IOp::Event(Stat::Applied));
    }
    // prod `:275`: `all_internal.extend(pre_transfer_internals);`
    extend_copy(&mut all_internal, pre);
    // prod `:277-287`: the synthetic alias(E_1)→target transfer,
    // Applied, carrying the input `amount` (`amount.clone()`, `:281`).
    all_internal.push(IOp::Transfer(amount, Stat::Applied));
    // prod `:288`: `all_internal.extend(internal_receipts);`
    extend_copy(&mut all_internal, rest);
    // prod `:293-297` + `:307-323`: top-level Applied wrapper with the
    // header amount zeroed.
    Receipt {
        top_amount: 0,
        top_applied: true,
        internals: all_internal,
    }
}

/// `build_failed_crac_receipt` (prod `:350-488`, RFC Example 4): same
/// list shape, but the event is BackTracked (`:414`), the synthetic
/// transfer is Failed yet still records the input amount (`:427-440`),
/// and the top-level status is Failed (`:446`). `pre` and `rest` pass
/// through UNCHANGED (`:367-369`, `:441-442`).
#[check(terminates)]
#[ensures(result.top_amount@ == 0)]
#[ensures(result.top_applied == false)]
#[ensures(result.internals@.len() == evix(has_event) + pre@.len() + 1 + rest@.len())]
#[ensures(has_event ==> result.internals@[0] == IOp::Event(Stat::BackTracked))]
#[ensures(forall<i: Int> 0 <= i && i < pre@.len()
          ==> result.internals@[evix(has_event) + i] == pre@[i])]
#[ensures(result.internals@[evix(has_event) + pre@.len()]
          == IOp::Transfer(amount, Stat::Failed))]
#[ensures(forall<i: Int> 0 <= i && i < rest@.len()
          ==> result.internals@[evix(has_event) + pre@.len() + 1 + i] == rest@[i])]
pub fn build_failed_crac_receipt(
    amount: u64,
    has_event: bool,
    pre: &Vec<IOp>,
    rest: &Vec<IOp>,
) -> Receipt {
    let mut all_internal: Vec<IOp> = Vec::new();
    // prod `:372-421`: the synthetic CRAC event, first, BackTracked
    // (`ContentResult::BackTracked`, `:414`).
    if has_event {
        all_internal.push(IOp::Event(Stat::BackTracked));
    }
    // prod `:423`: pre-transfer internals KEEP their status.
    extend_copy(&mut all_internal, pre);
    // prod `:427-440`: the failed transfer, recording the attempted
    // amount (`amount.clone()`, `:432`) with `ContentResult::Failed`.
    all_internal.push(IOp::Transfer(amount, Stat::Failed));
    // prod `:442`: internal receipts pass through unchanged.
    extend_copy(&mut all_internal, rest);
    // prod `:444-450` + `:460-471`: top-level Failed, header amount 0.
    Receipt {
        top_amount: 0,
        top_applied: false,
        internals: all_internal,
    }
}

/// **Theorem 1 — layout.** ∀ inputs, the built receipt's internal-op
/// list is EXACTLY `[event] ++ pre ++ [main_transfer(amount)] ++ rest`:
/// the lengths add up, the event (when present) is at index 0, every
/// `pre` element sits at `evix + i`, the main transfer at
/// `evix + |pre|`, every `rest` element at `evix + |pre| + 1 + i`.
#[check(terminates)]
#[ensures(result.internals@.len() == evix(has_event) + pre@.len() + 1 + rest@.len())]
#[ensures(has_event ==> result.internals@[0] == IOp::Event(Stat::Applied))]
#[ensures(forall<i: Int> 0 <= i && i < pre@.len()
          ==> result.internals@[evix(has_event) + i] == pre@[i])]
#[ensures(result.internals@[evix(has_event) + pre@.len()]
          == IOp::Transfer(amount, Stat::Applied))]
#[ensures(forall<i: Int> 0 <= i && i < rest@.len()
          ==> result.internals@[evix(has_event) + pre@.len() + 1 + i] == rest@[i])]
pub fn theorem_rb_layout(
    amount: u64,
    has_event: bool,
    pre: &Vec<IOp>,
    rest: &Vec<IOp>,
) -> Receipt {
    build_crac_receipt(amount, has_event, pre, rest)
}

/// **Theorem 2 — amount convention.** ∀ inputs — REGARDLESS of what the
/// internals contain — the main-transfer slot of the success receipt
/// carries exactly the crossing's input amount (class-(i): the
/// first-crossing value, never an aggregate of the internals), and the
/// TOP-LEVEL header amount is 0 (prod zeroes it, `:313-317` — the
/// "receipt value" convention lives on the internal op, not the
/// header).
#[check(terminates)]
#[ensures(result.internals@[evix(has_event) + pre@.len()]
          == IOp::Transfer(amount, Stat::Applied))]
#[ensures(result.top_amount@ == 0)]
pub fn theorem_rb_amount_convention(
    amount: u64,
    has_event: bool,
    pre: &Vec<IOp>,
    rest: &Vec<IOp>,
) -> Receipt {
    build_crac_receipt(amount, has_event, pre, rest)
}

/// **Theorem 3a — header is a label.** The durable delta of a receipt
/// is a function of its internal legs ONLY: two receipts with equal
/// internals have equal durable deltas, whatever their top-level
/// amount headers and statuses. (The anti-promise, pointwise: durable
/// state reconciles from the legs; the header field never enters.)
#[check(terminates)]
#[requires(r1.internals@ == r2.internals@)]
#[ensures(durable_delta(r1.internals@) == durable_delta(r2.internals@))]
pub fn theorem_rb_header_label(r1: &Receipt, r2: &Receipt) {}

/// **Theorem 3b — durable independence, success path.** ∀ inputs, the
/// durable delta of the success receipt is
/// `amount + durable_delta(pre) + durable_delta(rest)` — assembled
/// entirely from the APPLIED transfer legs (the synthetic main transfer
/// contributes `amount`; the Applied event contributes 0). The
/// top-level header amount is 0, so the header NEVER equals the durable
/// delta except by accident: reconcile from legs, the header is a
/// label.
#[check(terminates)]
#[ensures(result.top_amount@ == 0)]
#[ensures(durable_delta(result.internals@)
          == amount@ + durable_delta(pre@) + durable_delta(rest@))]
pub fn theorem_rb_durable_independence(
    amount: u64,
    has_event: bool,
    pre: &Vec<IOp>,
    rest: &Vec<IOp>,
) -> Receipt {
    let r = build_crac_receipt(amount, has_event, pre, rest);
    let s = snapshot!(r.internals@);
    let e = snapshot!(evix(has_event));
    let p = snapshot!(pre@.len());
    let q = snapshot!(rest@.len());
    // Split [0, e+p+1+q) at e, e+p, e+p+1 — explicit instance equalities.
    proof_assert!(lemma_split(*s, 0, *e, s.len());
        delta_range(*s, 0, s.len())
        == delta_range(*s, 0, *e) + delta_range(*s, *e, s.len()));
    proof_assert!(lemma_split(*s, *e, *e + *p, s.len());
        delta_range(*s, *e, s.len())
        == delta_range(*s, *e, *e + *p) + delta_range(*s, *e + *p, s.len()));
    proof_assert!(lemma_split(*s, *e + *p, *e + *p + 1, s.len());
        delta_range(*s, *e + *p, s.len())
        == delta_range(*s, *e + *p, *e + *p + 1)
           + delta_range(*s, *e + *p + 1, s.len()));
    // Event window delta is 0 (Applied event is not a transfer leg).
    proof_assert!(delta_range(*s, 0, *e) == 0);
    // Pre window == durable_delta(pre).
    proof_assert!(lemma_congr(*s, *e, pre@, 0, *p);
        delta_range(*s, *e, *e + *p) == delta_range(pre@, 0, *p));
    // Main transfer window is the singleton [e+p, e+p+1): leg = amount.
    proof_assert!(delta_range(*s, *e + *p, *e + *p + 1) == amount@);
    // Rest window == durable_delta(rest).
    proof_assert!(lemma_congr(*s, *e + *p + 1, rest@, 0, *q);
        delta_range(*s, *e + *p + 1, *e + *p + 1 + *q)
        == delta_range(rest@, 0, *q));
    proof_assert!(s.len() == *e + *p + 1 + *q);
    proof_assert!(durable_delta(pre@) == delta_range(pre@, 0, *p));
    proof_assert!(durable_delta(rest@) == delta_range(rest@, 0, *q));
    r
}

/// **Theorem 4 — failed builder adds nothing durable.** ∀ inputs, the
/// failed receipt's own contributions are inert: the event is
/// BackTracked and the main transfer Failed (RFC Example 4 shape), so
/// neither is an applied transfer leg — the durable delta is exactly
/// `durable_delta(pre) + durable_delta(rest)`, with the `amount`
/// argument ABSENT from the sum (it is recorded on the Failed leg for
/// indexers only). In particular, when the caller-passed internals
/// carry no applied transfer leg (pre are alias-forwarder originations;
/// execution internals are backtracked upstream by
/// `transform_result_backtrack`), the failed receipt's durable delta
/// is 0.
#[check(terminates)]
#[ensures(result.top_amount@ == 0)]
#[ensures(result.top_applied == false)]
#[ensures(has_event ==> result.internals@[0] == IOp::Event(Stat::BackTracked))]
#[ensures(result.internals@[evix(has_event) + pre@.len()]
          == IOp::Transfer(amount, Stat::Failed))]
#[ensures(durable_delta(result.internals@)
          == durable_delta(pre@) + durable_delta(rest@))]
#[ensures(durable_delta(pre@) == 0 && durable_delta(rest@) == 0
          ==> durable_delta(result.internals@) == 0)]
pub fn theorem_rb_failed_backtracks(
    amount: u64,
    has_event: bool,
    pre: &Vec<IOp>,
    rest: &Vec<IOp>,
) -> Receipt {
    let r = build_failed_crac_receipt(amount, has_event, pre, rest);
    let s = snapshot!(r.internals@);
    let e = snapshot!(evix(has_event));
    let p = snapshot!(pre@.len());
    let q = snapshot!(rest@.len());
    proof_assert!(lemma_split(*s, 0, *e, s.len());
        delta_range(*s, 0, s.len())
        == delta_range(*s, 0, *e) + delta_range(*s, *e, s.len()));
    proof_assert!(lemma_split(*s, *e, *e + *p, s.len());
        delta_range(*s, *e, s.len())
        == delta_range(*s, *e, *e + *p) + delta_range(*s, *e + *p, s.len()));
    proof_assert!(lemma_split(*s, *e + *p, *e + *p + 1, s.len());
        delta_range(*s, *e + *p, s.len())
        == delta_range(*s, *e + *p, *e + *p + 1)
           + delta_range(*s, *e + *p + 1, s.len()));
    // BackTracked event: not a transfer leg — contributes 0.
    proof_assert!(delta_range(*s, 0, *e) == 0);
    proof_assert!(lemma_congr(*s, *e, pre@, 0, *p);
        delta_range(*s, *e, *e + *p) == delta_range(pre@, 0, *p));
    // Failed transfer: not an APPLIED leg — contributes 0 despite
    // recording `amount`.
    proof_assert!(delta_range(*s, *e + *p, *e + *p + 1) == 0);
    proof_assert!(lemma_congr(*s, *e + *p + 1, rest@, 0, *q);
        delta_range(*s, *e + *p + 1, *e + *p + 1 + *q)
        == delta_range(rest@, 0, *q));
    proof_assert!(s.len() == *e + *p + 1 + *q);
    proof_assert!(durable_delta(pre@) == delta_range(pre@, 0, *p));
    proof_assert!(durable_delta(rest@) == delta_range(rest@, 0, *q));
    r
}
