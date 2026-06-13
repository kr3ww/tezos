//! **MIR-EFFECT-CONFINE — durable-state effect confinement of the Michelson
//! interpreter, proved as a CAPABILITY bound over the `CtxTrait` surface.**
//!
//! ## What this discharges (NAC A18.1, Michelson side)
//!
//! The Tezos X cross-runtime (NAC) campaign assumes **A18**: a Michelson
//! contract's entire durable-relevant effect is the `(storage', operations)`
//! it returns (or nothing on FAILWITH); the interpreter writes durable state
//! through NO other channel. NAC proves "the durable subtree under the A7
//! snapshot root reverts atomically", which only yields "the contract reverts
//! atomically" if A18 holds. This spike DISCHARGES the Michelson side of A18
//! at *capability/model fidelity*.
//!
//! ## The structural fact that makes a capability proof valid NOW
//!
//! The interpreter receives `interpret(ctx: &mut impl CtxTrait)` — its ONLY
//! handle to the world is `ctx`. So whatever durable footprint the interpreter
//! has is bounded by `CtxTrait`'s durable-write surface, *regardless of the
//! interpreter body*. We classified `CtxTrait`
//! (repo `~/git/tezos`, branch `francoisthire/michelson-fv`,
//! `contrib/mir/src/context.rs`):
//!
//! - **Read-only (`&self`), no durable mutation:** `amount`, `balance`,
//!   `level`, `sender`, `source`, `min_block_time`, `chain_id`,
//!   `self_address`, `voting_power`, `now`, `total_voting_power`,
//!   `operation_group_hash` (lines 117–148).
//! - **`&mut self`, NON-durable (in-memory only):** `gas`,
//!   `origination_counter`, `operation_counter` (in-memory sequence counters,
//!   lines 141–143), `set_view_context` (transient frame-restored view
//!   context, lines 172–187, proven frame-restored by MIR-DRV-VIEW),
//!   `lookup_entrypoints` / `big_map_get_type` / `lookup_view_storage_balance`
//!   (reads).
//! - **THE durable-write surface — exactly one:**
//!   `lazy_storage() -> Box<&mut dyn LazyStorage>` (line 145): big-map updates.
//! - **The scrutinised method:** `try_dispatch_enshrined_view` (line 199).
//!   VERDICT: **READ-ONLY on Michelson durable state.** Its production impl
//!   (`etherlink/.../tezos_execution/src/mir_ctx.rs:404`) dispatches three
//!   gateway views; `originOf`/`resolveAddress` take `host: &Host`
//!   (immutable, pure registry reads), and `staticcall_evm` issues a
//!   cross-runtime HTTP **GET** (`Method::GET`) via `registry.serve(host,
//!   journal, req)`. It RETURNS a value (or error); it performs no big-map
//!   write on the Michelson durable subtree. The journal/EVM bookkeeping it
//!   touches is the cross-runtime mechanism whose atomicity is NAC's A7
//!   snapshot concern, not a Michelson durable-write channel. It therefore
//!   adds NO durable-write capability beyond `lazy_storage`.
//!
//! ## Model
//!
//! We model the interpreter's view of durable state as `Seq<Int>` (one cell
//! per durable location), partitioned by a boundary `bm`: locations
//! `[0, bm)` are the **big-map region** (writable via `lazy_storage`),
//! locations `[bm, len)` are **every other durable location**. The capability
//! alphabet is an enum with one variant per `CtxTrait` durable-relevant
//! method shape:
//!   * `Read` — any of the `&self` / non-durable `&mut self` methods, and
//!     `try_dispatch_enshrined_view` (read-only verdict above): NO durable write.
//!   * `LazyWrite { loc, val }` — a `lazy_storage`-mediated big-map update at
//!     location `loc` (the contract guarantees `loc < bm`, the typed big-map
//!     region; an out-of-region index is rejected — modelled by `loc < bm`
//!     guarding the actual mutation).
//!
//! A program is any `Seq<Cap>`. `run` is the generic stepper. The CONFINEMENT
//! THEOREM (`lemma_confinement`): for ANY program, every location `i` with
//! `i >= bm` is pointwise unchanged between the initial and final durable
//! state. Because the bound is over the TRAIT alphabet, the real interpreter
//! body is not needed — any interpreter that only touches the world through
//! `CtxTrait` is an instance.
//!
//! ## What this does NOT cover (residual = MIR-UNIFY)
//!
//! This proves the capability bound at *model fidelity*. Wiring it to the
//! executable interpreter (showing the real `interpret` body emits exactly a
//! `Seq<Cap>` over the real `CtxTrait` impl, and that `lazy_storage` writes
//! land only in the typed big-map region of the real durable tree) is the
//! residual MIR-UNIFY. The capability classification itself was done by
//! reading the production trait + impls (file:line above) — that step is
//! human-checked, not machine-proved here.

#![cfg_attr(not(creusot), allow(unused))]
use creusot_std::logic::{Int, Seq};
use creusot_std::prelude::*;

// ===========================================================================
// Durable state: a flat Seq<Int> of cells, partitioned at boundary `bm`.
//   - cells [0, bm)   : big-map region (lazy_storage-writable)
//   - cells [bm, len) : every OTHER durable location (must never change)
// ===========================================================================

/// The capability alphabet: one constructor per durable-relevant shape of a
/// `CtxTrait` method. `Read` stands for the entire read-only + non-durable
/// `&mut self` surface AND `try_dispatch_enshrined_view` (read-only verdict).
/// `LazyWrite` stands for the single durable-write method `lazy_storage`.
pub enum Cap {
    /// Any non-durable capability call: reads, gas, counters, set_view_context,
    /// try_dispatch_enshrined_view. Produces no durable mutation.
    Read,
    /// A big-map update via `lazy_storage`, writing `val` at durable location
    /// `loc`. The typed big-map invariant guarantees `loc < bm`.
    LazyWrite { loc: Int, val: Int },
}

/// Apply ONE capability to the durable state, given the big-map boundary `bm`.
///
/// This is the per-method contract, encoded operationally:
///   * `Read` returns the state unchanged (its `#[ensures]` would be
///     `(^self).durable@ == self.durable@`);
///   * `LazyWrite { loc, val }` writes `val` at `loc` ONLY when `loc` lies in
///     the big-map region (`0 <= loc < bm`); otherwise it is a no-op. This is
///     the ONLY constructor that may change `durable`, and even then only
///     inside `[0, bm)`.
#[logic]
pub fn step(d: Seq<Int>, bm: Int, c: Cap) -> Seq<Int> {
    pearlite! {
        match c {
            Cap::Read => d,
            Cap::LazyWrite { loc, val } =>
                if 0 <= loc && loc < bm && loc < d.len() {
                    d.set(loc, val)
                } else {
                    d
                },
        }
    }
}

/// Run a whole program (a `Seq<Cap>`) left-to-right. Generic over the
/// interpreter body: any interpreter whose only world-handle is `CtxTrait`
/// emits a sequence of these capability calls.
#[logic]
#[variant(prog.len())]
pub fn run(d: Seq<Int>, bm: Int, prog: Seq<Cap>) -> Seq<Int> {
    pearlite! {
        if prog.len() == 0 {
            d
        } else {
            run(step(d, bm, prog[0]), bm, prog.subsequence(1, prog.len()))
        }
    }
}

// ===========================================================================
// Single-step confinement
// ===========================================================================

/// **One step never changes the length of the durable state.**
/// (No capability adds or removes durable locations.)
#[logic]
#[ensures(step(d, bm, c).len() == d.len())]
pub fn lemma_step_len(d: Seq<Int>, bm: Int, c: Cap) {
    pearlite! {
        match c {
            Cap::Read => (),
            Cap::LazyWrite { loc, val } => (),
        }
    }
}

/// **One step touches NO location outside the big-map region.**
/// For every location `i` with `i >= bm`, the cell is unchanged.
#[logic]
#[requires(0 <= i && i < d.len())]
#[requires(bm <= i)]
#[ensures(step(d, bm, c).len() == d.len())]
#[ensures(step(d, bm, c)[i] == d[i])]
pub fn lemma_step_confined(d: Seq<Int>, bm: Int, c: Cap, i: Int) {
    pearlite! {
        match c {
            Cap::Read => (),
            // LazyWrite only mutates `loc`, and `loc < bm <= i`, so `i` is
            // untouched. `Seq::set` leaves all other indices fixed.
            Cap::LazyWrite { loc, val } => (),
        }
    }
}

// ===========================================================================
// Whole-program confinement — THE THEOREM
// ===========================================================================

/// **Length preservation across a whole program.**
#[logic]
#[variant(prog.len())]
#[ensures(run(d, bm, prog).len() == d.len())]
pub fn lemma_run_len(d: Seq<Int>, bm: Int, prog: Seq<Cap>) {
    pearlite! {
        if prog.len() == 0 {
            ()
        } else {
            lemma_step_len(d, bm, prog[0]);
            lemma_run_len(step(d, bm, prog[0]), bm, prog.subsequence(1, prog.len()));
        }
    }
}

/// **CONFINEMENT THEOREM (MIR-EFFECT-CONFINE).**
///
/// For ANY program `prog` over the `CtxTrait` capability alphabet, and any
/// durable location `i` OUTSIDE the big-map region (`bm <= i < len`), the
/// final durable cell equals the initial one:
///
/// ```text
///   run(d, bm, prog)[i] == d[i]    for all  bm <= i < d.len()
/// ```
///
/// i.e. the interpreter's durable footprint is contained in `[0, bm)`, the
/// region written exclusively via `lazy_storage`. No other durable location
/// is ever touched — through reads, gas, counters, `set_view_context`, or the
/// cross-runtime `try_dispatch_enshrined_view`. This is precisely NAC's A18.1
/// on the Michelson side, at capability/model fidelity.
#[logic]
#[variant(prog.len())]
#[requires(0 <= i && i < d.len())]
#[requires(bm <= i)]
#[ensures(run(d, bm, prog).len() == d.len())]
#[ensures(run(d, bm, prog)[i] == d[i])]
pub fn lemma_confinement(d: Seq<Int>, bm: Int, prog: Seq<Cap>, i: Int) {
    pearlite! {
        if prog.len() == 0 {
            ()
        } else {
            // The first step leaves cell `i` fixed (i is outside the big-map
            // region) and preserves length.
            lemma_step_confined(d, bm, prog[0], i);
            // The remaining program, run on the post-step state, also leaves
            // cell `i` fixed — by induction. `lemma_step_confined` gives us
            // step(..)[i] == d[i] and step(..).len() == d.len(), so `i` is
            // still in range and still outside the big-map region.
            lemma_confinement(step(d, bm, prog[0]), bm, prog.subsequence(1, prog.len()), i);
        }
    }
}

// ===========================================================================
// Corollary: the "rest of durable state" is pointwise identical — the form
// NAC consumes ("the durable subtree outside the contract's big-map writes is
// untouched, hence reverting the big-map region reverts the whole effect").
// ===========================================================================

/// **Region-equality corollary.** Two durable states agree on the whole
/// non-big-map region `[bm, len)` after running any program, iff they agreed
/// before — here specialised to: the post-run state agrees with the pre-run
/// state on that entire region. Stated pointwise (Creusot/Why3 friendly):
/// the predicate "`run` preserves every out-of-region cell" holds for all `i`.
#[logic]
#[requires(0 <= bm)]
#[ensures(forall<i: Int> bm <= i && i < d.len() ==> run(d, bm, prog)[i] == d[i])]
#[ensures(run(d, bm, prog).len() == d.len())]
pub fn lemma_confinement_region(d: Seq<Int>, bm: Int, prog: Seq<Cap>) {
    pearlite! {
        lemma_run_len(d, bm, prog);
        // Instantiate the pointwise theorem for every out-of-region i.
        proof_assert! {
            forall<i: Int> 0 <= i && i < d.len() && bm <= i ==>
                { lemma_confinement(d, bm, prog, i); run(d, bm, prog)[i] == d[i] }
        };
    }
}
