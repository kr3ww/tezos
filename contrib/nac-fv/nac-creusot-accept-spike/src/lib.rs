//! NAC GAS-2 — acceptance shape: every gas value the Tezos runtime
//! reports back to the EVM gateway is either `<=` the request's
//! `X-Tezos-Gas-Limit` (operation tier) or the deliberate `u64::MAX`
//! sentinel (early-parse tier). No third shape exists.
//!
//! Recopy of master at 92c762837e:
//!
//! Counter — `etherlink/kernel_latest/tezos_execution/src/gas.rs`:
//!  - `TezlinkOperationGas` (`:62-77`): `initial_limit` is set at
//!    construction and **never modified**; `remaining` is an
//!    `mir::gas::Gas` (`contrib/mir/src/gas.rs:12-14`, an
//!    `Option<u32>` of milligas).
//!  - `start_milligas` (`:165-185`): rejects `limit > MAX_LIMIT`
//!    (`3_000_000_000` milligas, `:134`), then sets
//!    `initial_limit = limit`, `remaining = Gas::new(limit)`.
//!  - `consume` (`:249-251`) delegates to `mir::gas::Gas::consume`
//!    (`contrib/mir/src/gas.rs:94-101`): `checked_sub` LATCH — the
//!    counter goes `None` on underflow, stays `None` forever, and
//!    every consume on a `None` counter returns `OutOfGas`.
//!  - `total_milligas_consumed` (`:241-246`):
//!    `Some(r) => initial_limit - r`, `None => initial_limit`.
//!
//! Responder — `etherlink/kernel_latest/tezosx-tezos-runtime/src/lib.rs`:
//!  - `serve` (`:1218-1252`) initializes `consumed_milligas = u64::MAX`
//!    (`:1238`, comment `:1234-1237`: "if execute_request fails before
//!    writing the actual value (early setup error), the caller sees
//!    full gas consumption rather than a free call").
//!  - `execute_entrypoint_call` starts the counter from the request's
//!    `X-Tezos-Gas-Limit` (`:604`); failures BEFORE that point (url
//!    parse `:599`, header parse `:600`, `start_milligas` error) return
//!    without touching `consumed_milligas` — that is the EARLY tier.
//!  - once the counter exists, BOTH exits write the counter:
//!    failure `*consumed_milligas = gas.total_milligas_consumed().into()`
//!    (`:903`) and success (`:960`) — that is the OPERATION tier.
//!  - `finalize_response` (`:164-177`) forwards `consumed_milligas`
//!    into the response unchanged.
//!
//! What this spike proves:
//!  1. `theorem_gas2_counter_invariant` — for ANY sequence of consume
//!     calls, `total_milligas_consumed() <= limit` (the counter never
//!     over-reports; by construction of the checked-sub latch).
//!  2. `theorem_gas2_acceptance_shape` — for ANY request (parse
//!     outcome, limit, program), the response gas `g` satisfies
//!     `g <= limit \/ g == u64::MAX`, and `g == u64::MAX` occurs
//!     EXACTLY on the early tier (operation-tier gas is bounded by
//!     `MAX_LIMIT = 3e9 < u64::MAX`, so the shapes never overlap).
#![cfg_attr(not(creusot), allow(unused))]
use creusot_std::logic::{Int, Seq};
use creusot_std::prelude::*;

/// prod: `mir::gas::OutOfGas` (`contrib/mir/src/gas.rs:22`).
/// (No derives — the campaign's DeepModel/ambiguity trap.)
pub struct OutOfGas;

/// prod: `GasLimitError` (`gas.rs:81-90`), collapsed to a unit.
pub struct GasLimitError;

/// prod `TezlinkOperationGas` (`gas.rs:62-77`) fused with the backing
/// `mir::gas::Gas { milligas_amount: Option<u32> }`
/// (`contrib/mir/src/gas.rs:12-14`). `current_limit` (the movable
/// baseline for `get_and_reset_milligas_consumed`) is dropped: it
/// never feeds `total_milligas_consumed`, which only reads
/// `initial_limit` and `remaining` (`gas.rs:241-246`).
pub struct OpGas {
    /// "set at construction, **Never modified**" (`gas.rs:63-66`).
    pub initial_limit: u64,
    /// `mir::gas::Gas.milligas_amount`: `None` = exhausted (latched).
    pub remaining: Option<u64>,
}

/// prod `TezlinkOperationGas::MAX_LIMIT` =
/// `tezosx_constants::MICHELSON_MAX_MILLIGAS_PER_OPERATION` =
/// 30_000_000 EVM gas x 100 milligas/gas = 3_000_000_000 (`gas.rs:124-134`).
#[logic]
pub fn max_limit() -> Int {
    pearlite! { 3000000000 }
}

/// `u64::MAX`, the early-tier sentinel (`lib.rs:1238`).
#[logic]
pub fn u64_max() -> Int {
    pearlite! { 18446744073709551615 }
}

/// Counter sanity: the limit passed `start_milligas`'s cap check, and
/// a live counter never holds more than it started with (`remaining`
/// only ever decreases via checked subtraction).
#[logic]
pub fn og_inv(g: OpGas) -> bool {
    pearlite! {
        g.initial_limit@ <= max_limit()
        && match g.remaining {
            Some(r) => r@ <= g.initial_limit@,
            None => true,
        }
    }
}

/// Logic shadow of `total_milligas_consumed` (`gas.rs:241-246`).
#[logic]
pub fn total_l(g: OpGas) -> Int {
    pearlite! {
        match g.remaining {
            Some(r) => g.initial_limit@ - r@,
            None => g.initial_limit@,
        }
    }
}

impl OpGas {
    /// prod `start_milligas` (`gas.rs:165-185`): reject
    /// `limit > MAX_LIMIT`, otherwise
    /// `initial_limit = current_limit = limit, remaining = Gas::new(limit)`.
    #[check(terminates)]
    #[ensures(match result {
        Ok(g) => limit@ <= max_limit()
                 && og_inv(g)
                 && g.initial_limit == limit
                 && total_l(g) == 0,
        Err(_) => limit@ > max_limit(),
    })]
    pub fn start_milligas(limit: u64) -> Result<OpGas, GasLimitError> {
        if limit > 3_000_000_000u64 {
            // gas.rs:166-171 GasLimitTooHigh
            return Err(GasLimitError);
        }
        Ok(OpGas {
            initial_limit: limit,
            remaining: Some(limit),
        })
    }

    /// prod `consume` (`gas.rs:249-251`) = `mir::gas::Gas::consume`
    /// (`contrib/mir/src/gas.rs:94-101`):
    /// `milligas_amount = milligas_amount.and_then(|m| m.checked_sub(cost))`,
    /// `Err(OutOfGas)` iff the result is `None`. The latch: a `None`
    /// counter stays `None`.
    #[check(terminates)]
    #[requires(og_inv(*self))]
    #[ensures(og_inv(^self))]
    #[ensures((^self).initial_limit == (*self).initial_limit)]
    pub fn consume(&mut self, cost: u64) -> Result<(), OutOfGas> {
        match self.remaining {
            Some(r) => {
                if cost <= r {
                    self.remaining = Some(r - cost);
                    Ok(())
                } else {
                    // checked_sub underflow: latch to None, report OutOfGas.
                    self.remaining = None;
                    Err(OutOfGas)
                }
            }
            // already exhausted: stays None (and_then on None).
            None => Err(OutOfGas),
        }
    }

    /// prod `total_milligas_consumed` (`gas.rs:241-246`):
    /// "Cannot overflow: both `initial_limit` and `remaining` are
    /// `u32`, and `remaining <= initial_limit` is maintained by
    /// `consume`" (`gas.rs:239-240`) — here that comment is the
    /// `og_inv` precondition, discharged at every call site.
    #[check(terminates)]
    #[requires(og_inv(*self))]
    #[ensures(result@ == total_l(*self))]
    #[ensures(result@ <= (*self).initial_limit@)]
    pub fn total_milligas_consumed(&self) -> u64 {
        match self.remaining {
            Some(r) => self.initial_limit - r,
            None => self.initial_limit,
        }
    }
}

/// THEOREM 1 (counter invariant): start the counter from any accepted
/// `limit`, run ANY sequence of consume calls (any costs, any number,
/// over-consumption included), and the reported total never exceeds
/// the limit. This is the by-construction half of NAC-GAS-2: prod's
/// `:903`/`:960` writes are images of this function's return value.
#[check(terminates)]
#[requires(limit@ <= max_limit())]
#[ensures(result@ <= limit@)]
pub fn theorem_gas2_counter_invariant(limit: u64, costs: &Vec<u64>) -> u64 {
    let mut gas = match OpGas::start_milligas(limit) {
        Ok(g) => g,
        // Unreachable under the requires (start only rejects
        // limit > MAX_LIMIT); 0 <= limit closes the branch anyway.
        Err(_) => return 0,
    };
    let mut i: usize = 0;
    #[variant(costs@.len() - i@)]
    #[invariant(i@ <= costs@.len())]
    #[invariant(og_inv(gas))]
    #[invariant(gas.initial_limit == limit)]
    while i < costs.len() {
        // Over-consumption is a catchable OutOfGas; the counter
        // latches and keeps accepting (and refusing) further calls.
        let _ = gas.consume(costs[i]);
        i += 1;
    }
    gas.total_milligas_consumed()
}

/// The request shape the dispatcher sees, collapsed to what decides
/// the gas-acceptance shape:
///  - `parse_ok`: url + header parsing before the counter exists
///    (`lib.rs:599-600`) — `false` = early-tier failure.
///  - `gas_limit`: the `X-Tezos-Gas-Limit` header value (milligas),
///    fed to `start_milligas` (`lib.rs:604`).
///  - `costs`: the operation's gas demands, one per execution step
///    (Michelson interpretation, storage reads/writes, ... —
///    all collapsed to their `consume` calls).
pub struct Request {
    pub parse_ok: bool,
    pub gas_limit: u64,
    pub costs: Vec<u64>,
}

/// The response as the EVM gateway sees it: a success bit and the
/// `X-Tezos-Gas-Consumed` value (`finalize_response`, `lib.rs:164-177`).
pub struct Response {
    pub ok: bool,
    pub gas: u64,
}

/// EARLY tier: the request dies before the counter exists — either
/// parsing fails (`lib.rs:599-600`) or `start_milligas` rejects the
/// limit (`lib.rs:604`, `gas.rs:166-171`).
#[logic]
pub fn early_tier(r: Request) -> bool {
    pearlite! { !r.parse_ok || r.gas_limit@ > max_limit() }
}

/// prod `execute_request`/`execute_entrypoint_call`
/// (`lib.rs:525-570`/`:574-961`), collapsed to the gas dataflow:
/// early failures return WITHOUT touching `consumed`; once the counter
/// exists, both the failure exit (`:903`) and the success exit
/// (`:960`) write `gas.total_milligas_consumed()`.
#[check(terminates)]
#[ensures(early_tier(*req) ==> ^consumed == *consumed)]
#[ensures(!early_tier(*req)
          ==> (^consumed)@ <= req.gas_limit@ && (^consumed)@ <= max_limit())]
pub fn execute_request_model(req: &Request, consumed: &mut u64) -> bool {
    if !req.parse_ok {
        // lib.rs:599-600 — url/header parse error, `consumed` untouched.
        return false;
    }
    let mut gas = match OpGas::start_milligas(req.gas_limit) {
        Ok(g) => g,
        // lib.rs:604-605 — "Failed to start gas", `consumed` untouched.
        Err(_) => return false,
    };
    let mut failed = false;
    let mut i: usize = 0;
    #[variant(req.costs@.len() - i@)]
    #[invariant(i@ <= req.costs@.len())]
    #[invariant(og_inv(gas))]
    #[invariant(gas.initial_limit == req.gas_limit)]
    while i < req.costs.len() {
        if !failed {
            match gas.consume(req.costs[i]) {
                Ok(()) => {}
                // OutOfGas aborts the operation (error propagates to
                // the `:903` failure exit); the counter is latched at
                // None so `total_milligas_consumed()` = initial_limit.
                Err(_) => failed = true,
            }
        }
        i += 1;
    }
    // Failure exit lib.rs:903 and success exit lib.rs:960 are the SAME
    // write: `*consumed_milligas = gas.total_milligas_consumed().into()`.
    *consumed = gas.total_milligas_consumed();
    !failed
}

/// prod `serve` (`lib.rs:1218-1252`): seed the sentinel, run, forward
/// whatever `consumed_milligas` ended up as (`finalize_response`).
#[check(terminates)]
#[ensures(early_tier(*req) ==> result.gas@ == u64_max())]
#[ensures(!early_tier(*req)
          ==> result.gas@ <= req.gas_limit@ && result.gas@ <= max_limit())]
pub fn serve(req: &Request) -> Response {
    // lib.rs:1238 — "Default to max: if execute_request fails before
    // writing the actual value (early setup error), the caller sees
    // full gas consumption rather than a free call."
    let mut consumed_milligas: u64 = 18_446_744_073_709_551_615u64; // u64::MAX
    let ok = execute_request_model(req, &mut consumed_milligas);
    // finalize_response (lib.rs:164-177) forwards the value unchanged.
    Response {
        ok,
        gas: consumed_milligas,
    }
}

/// THEOREM 2 (acceptance shape): for EVERY request — any parse
/// outcome, any limit, any program — the response gas `g` satisfies:
///  1. `g <= X-Tezos-Gas-Limit  \/  g == u64::MAX` (no third shape);
///  2. early tier  ==>  `g == u64::MAX` (the deliberate sentinel);
///  3. `g == u64::MAX`  ==>  early tier (operation-tier gas is capped
///     by `MAX_LIMIT = 3e9 < u64::MAX`, so the sentinel can never be
///     confused with a real measurement).
#[check(terminates)]
#[ensures(result.gas@ <= req.gas_limit@ || result.gas@ == u64_max())]
#[ensures(early_tier(*req) ==> result.gas@ == u64_max())]
#[ensures(result.gas@ == u64_max() ==> early_tier(*req))]
pub fn theorem_gas2_acceptance_shape(req: &Request) -> Response {
    serve(req)
}

/// THEOREM 3 (GET/view tier + nested counter): the view path
/// (`view.rs:161-401`) shares the operation tier's two-tier shape —
/// the IIFE leaves the `u64::MAX` sentinel on any pre-counter error
/// (`view.rs:299-305`) and writes the real `total_milligas_consumed()`
/// otherwise (`view.rs:400`). The one genuinely new fact is the NESTED
/// counter (`lib.rs:1143` opens `start_milligas(remaining)` inside an
/// outer budget): a counter started from any `outer_rem <= limit`
/// reports `<= limit` for ANY consume sequence. So nesting cannot break
/// the acceptance shape — the inner total is bounded by the outer
/// limit, transitively.
#[check(terminates)]
#[requires(outer_rem@ <= limit@)]
#[requires(limit@ <= max_limit())]
#[ensures(result@ <= limit@)]
pub fn theorem_gas2_nested_view(outer_rem: u64, limit: u64, costs: &Vec<u64>) -> u64 {
    // The nested counter starts from the outer's remaining budget.
    let mut gas = match OpGas::start_milligas(outer_rem) {
        Ok(g) => g,
        Err(_) => return 0, // outer_rem <= limit <= MAX_LIMIT: unreachable
    };
    let mut i: usize = 0;
    #[invariant(og_inv(gas))]
    #[invariant(gas.initial_limit == outer_rem)]
    #[variant(costs@.len() - i@)]
    while i < costs.len() {
        let _ = gas.consume(costs[i]);
        i += 1;
    }
    let consumed = gas.total_milligas_consumed();
    // consumed <= initial_limit == outer_rem <= limit (transitivity).
    proof_assert!(consumed@ <= outer_rem@);
    consumed
}
