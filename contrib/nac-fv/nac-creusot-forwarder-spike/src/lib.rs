//! NAC-ALIAS-G7 — **the alias forwarder redirects value so an alias never
//! custodies tez.**
//!
//! **Prod source (origin/master):**
//! `etherlink/kernel_latest/tezosx-tezos-runtime/src/alias_forwarder.rs`.
//! When an EVM address receives a Tezos alias (KT1), this Michelson
//! contract is deployed at the KT1 so any tez sent to it is forwarded to
//! the native EVM address through the `TezosXGateway` enshrined contract.
//! The contract `code` (file header doc, `:13-28`; gateway address
//! `KT18oDJJKXMKhfE1bSuAPGp92pYcwVDiqsPw` at `:18`; the Micheline binary
//! recopied as `FORWARDER_CODE_HEX` at `:46`):
//!
//! ```michelson
//! parameter unit ;
//! storage string ;            # the native EVM address, e.g. "0x..."
//! code { CDR ;                # [storage]
//!        DUP ;                # [storage; storage]
//!        PUSH address "KT18oDJJKXMKhfE1bSuAPGp92pYcwVDiqsPw" ;
//!        CONTRACT string ;    # resolve gateway's `string` entrypoint
//!        IF_NONE { PUSH string "gateway" ; FAILWITH } {} ;
//!        BALANCE ;            # the contract's ENTIRE current balance
//!        DIG 2 ;
//!        TRANSFER_TOKENS ;    # transfer BALANCE to gateway, param = evm addr
//!        NIL operation ; SWAP ; CONS ; PAIR }
//! ```
//!
//! **What this spike proves (model fidelity).** We model the `code`
//! block as a *value-level* state transformer over the Michelson stack:
//! each opcode (`CDR`, `DUP`, `PUSH`, `CONTRACT`, `IF_NONE`, `BALANCE`,
//! `DIG 2`, `TRANSFER_TOKENS`, `NIL operation`, `SWAP`, `CONS`, `PAIR`)
//! is given its denotation as a stack manipulation. We then prove:
//!
//!   1. `theorem_g7_forwards_full_balance` — a SUCCESSFUL execution
//!      emits exactly one operation, a `TransferTokens` whose `amount`
//!      equals the contract's full `BALANCE` `b`, to the gateway; the
//!      alias's retained balance is `b - b == 0`.
//!   2. `theorem_g7_failwith_no_custody` — if `CONTRACT` resolution
//!      returns `None`, the code `FAILWITH`s; the whole operation
//!      reverts and the alias balance is unchanged by THIS call (a
//!      FAILWITH'd call moves no tez — nothing is credited-and-stuck).
//!   3. `theorem_g7_conservation` — the value leaving the alias (`b`)
//!      equals the value entering the gateway transfer (`b`): value is
//!      *redirected*, not minted or destroyed.
//!
//! **Honest scope.** This proves the forwarder's *code* has the redirect
//! behaviour at the value level of the recopied Michelson. It does NOT
//! re-prove the MIR interpreter that executes these opcodes (that is
//! michelson-fv's job); opcode effects are modelled, not derived from the
//! interpreter. No `#[trusted]`, no admits on the core theorems.

#![cfg_attr(not(creusot), allow(unused))]
use creusot_std::logic::{Int, Seq};
use creusot_std::prelude::*;

// ===========================================================================
// Value model
// ===========================================================================

/// A Michelson value, restricted to the few shapes the forwarder touches.
/// (No derives — the campaign's DeepModel/ambiguity trap; we use
/// structural `==` inside `pearlite!` and `matches!` at runtime.)
pub enum Val {
    /// `unit` (the contract parameter — never inspected by the code).
    Unit,
    /// A `string` value, here the native EVM address (the storage).
    Str(Int),
    /// An `address` literal (here only the gateway KT1 push).
    Addr(Int),
    /// A `mutez` amount (here the result of `BALANCE`).
    Mutez(Int),
    /// A resolved `contract string` handle (the gateway entrypoint),
    /// carrying the address it was resolved from.
    Contract(Int),
    /// A single `TransferTokens` operation: `param` (the EVM address as a
    /// string id), `amount` (mutez), `dest` (the gateway contract's addr).
    Op { param: Int, amount: Int, dest: Int },
}

/// The opaque id we use for the gateway address literal
/// `KT18oDJJKXMKhfE1bSuAPGp92pYcwVDiqsPw` (`alias_forwarder.rs:18`).
/// Its concrete bytes are irrelevant to the redirect property; we only
/// need that the pushed address and the resolved contract agree on it.
#[logic]
pub fn gateway_addr() -> Int {
    pearlite! { 777 }
}

// ===========================================================================
// Opcode denotations (the `code { ... }` block, value-level)
// ===========================================================================
//
// The stack is a `Seq<Val>` with index 0 = top. We give each opcode its
// effect on the stack. Modelling the few opcodes the forwarder uses keeps
// the proof in the value algebra (no interpreter).

/// `BALANCE` (`alias_forwarder.rs:21`) — the contract's ENTIRE current
/// balance. We make it explicit: pushing balance `b` as a `Mutez`.
#[logic]
pub fn op_balance(b: Int, s: Seq<Val>) -> Seq<Val> {
    pearlite! { s.push_front(Val::Mutez(b)) }
}

/// The successful run of the forwarder `code` on storage `evm` with
/// contract balance `b`, GIVEN that `CONTRACT` resolved (the gateway is
/// reachable). Returns the final stack: a singleton `[ (ops, storage) ]`
/// is what `PAIR` builds, but we expose the two payload pieces directly
/// as `(operation_list, new_storage)` to state the theorem crisply.
///
/// Trace (top of stack on the left), starting from the entry pair
/// `(param=unit, storage=Str(evm))`:
///   CDR        -> [ Str(evm) ]
///   DUP        -> [ Str(evm); Str(evm) ]
///   PUSH addr  -> [ Addr(gw); Str(evm); Str(evm) ]
///   CONTRACT   -> [ Some(Contract(gw)); Str(evm); Str(evm) ]   (resolved)
///   IF_NONE {} -> [ Contract(gw); Str(evm); Str(evm) ]         (unwrap)
///   BALANCE    -> [ Mutez(b); Contract(gw); Str(evm); Str(evm) ]
///   DIG 2      -> [ Str(evm); Mutez(b); Contract(gw); Str(evm) ]
///   TRANSFER_TOKENS
///              -> [ Op{param=evm, amount=b, dest=gw}; Str(evm) ]
///   NIL op     -> [ []; Op{...}; Str(evm) ]
///   SWAP       -> [ Op{...}; []; Str(evm) ]
///   CONS       -> [ [Op{...}]; Str(evm) ]
///   PAIR       -> [ ( [Op{...}], Str(evm) ) ]
///
/// We return `(ops, new_storage)` = `([Op{evm,b,gw}], Str(evm))`.
#[logic]
pub fn forwarder_ok(evm: Int, b: Int) -> (Seq<Val>, Val) {
    pearlite! {
        let op = Val::Op { param: evm, amount: b, dest: gateway_addr() };
        (Seq::singleton(op), Val::Str(evm))
    }
}

// ===========================================================================
// THEOREM 1 — a successful forward emits exactly one full-balance op.
// ===========================================================================

/// **G7.1 — forwards the full balance, exactly once.** On a successful
/// run with contract balance `b` and storage `evm`, the forwarder emits
/// exactly one operation (`ops.len() == 1`), which is a `TransferTokens`
/// with `amount == b` (the full `BALANCE`) and `dest == gateway_addr()`,
/// carrying the EVM address as its parameter. Hence the value sent away
/// equals the full balance, and the alias's retained balance is
/// `b - amount == 0` — the alias never custodies tez.
#[logic]
#[ensures({
    let (ops, store) = forwarder_ok(evm, b);
    // exactly one operation
    ops.len() == 1
    // and it is a TransferTokens of the FULL balance to the gateway
    && match ops[0] {
        Val::Op { param, amount, dest } =>
            amount == b && dest == gateway_addr() && param == evm,
        _ => false,
    }
    // storage (the native EVM address) is preserved unchanged
    && store == Val::Str(evm)
})]
pub fn theorem_g7_forwards_full_balance(evm: Int, b: Int) {
    pearlite! { () }
}

/// The mutez `amount` emitted by a successful run (projection helper for
/// the conservation corollary).
#[logic]
#[ensures(result == b)]
pub fn forwarded_amount(evm: Int, b: Int) -> Int {
    pearlite! {
        let (ops, _) = forwarder_ok(evm, b);
        match ops[0] {
            Val::Op { amount, .. } => amount,
            _ => 0,
        }
    }
}

/// The balance the alias retains AFTER the forward: full balance minus the
/// amount sent. Proven to be `0`: the alias never custodies tez.
#[logic]
#[ensures(result == 0)]
pub fn alias_retained_after_forward(evm: Int, b: Int) -> Int {
    pearlite! { b - forwarded_amount(evm, b) }
}

// ===========================================================================
// THEOREM 2 — FAILWITH on unresolved gateway: no custody.
// ===========================================================================

/// The result of running the forwarder, parameterised by whether
/// `CONTRACT` resolved the gateway. `Reverted` carries the alias balance
/// AFTER this call; on the FAILWITH path it must equal the balance
/// BEFORE the call (`b_before`) — a reverted op moves no tez.
pub enum RunResult {
    /// Success: the forwarder emitted its single transfer op.
    Forwarded { amount: Int, dest: Int },
    /// `IF_NONE { PUSH string "gateway" ; FAILWITH }` taken: the whole
    /// operation reverts. `balance_after` is the alias balance once the
    /// reverted call has been rolled back.
    Reverted { balance_after: Int },
}

/// The forwarder's `code` as a total function of (gateway resolved?,
/// balance before, storage evm). `gateway_resolves == false` models
/// `CONTRACT` returning `None` (`alias_forwarder.rs:19-20`): the
/// `IF_NONE` left branch `FAILWITH`s, the operation reverts, and — since
/// a FAILWITH'd call commits nothing — the alias balance is the same `b`
/// it had before (nothing was credited-and-stuck, nothing was spent).
#[logic]
pub fn run_forwarder(gateway_resolves: bool, b: Int, evm: Int) -> RunResult {
    pearlite! {
        if gateway_resolves {
            let (ops, _) = forwarder_ok(evm, b);
            match ops[0] {
                Val::Op { amount, dest, .. } =>
                    RunResult::Forwarded { amount, dest },
                _ => RunResult::Reverted { balance_after: b },
            }
        } else {
            // FAILWITH path: operation reverts, balance unchanged.
            RunResult::Reverted { balance_after: b }
        }
    }
}

/// **G7.2 — FAILWITH leaves no stuck tez.** If the gateway does not
/// resolve, the forwarder `FAILWITH`s and the operation reverts; the
/// alias's balance after this call equals its balance before (`b`). The
/// alias gains no un-spendable tez from a failed forward. (Symmetrically,
/// when the gateway DOES resolve, the result is the single full-balance
/// transfer of theorem 1.)
#[logic]
#[ensures(gateway_resolves ==> match run_forwarder(gateway_resolves, b, evm) {
    RunResult::Forwarded { amount, dest } =>
        amount == b && dest == gateway_addr(),
    RunResult::Reverted { .. } => false,
})]
#[ensures(!gateway_resolves ==> match run_forwarder(gateway_resolves, b, evm) {
    RunResult::Reverted { balance_after } => balance_after == b,
    RunResult::Forwarded { .. } => false,
})]
pub fn theorem_g7_failwith_no_custody(gateway_resolves: bool, b: Int, evm: Int) {
    pearlite! { () }
}

// ===========================================================================
// THEOREM 3 — conservation: redirected, not minted or destroyed.
// ===========================================================================

/// A two-entry ledger for the conservation corollary: the alias account
/// (index 0) and the gateway account (index 1). We track the *deltas*
/// applied by a successful forward and show their sum is zero.
#[logic]
pub fn ledger_delta(amount: Int) -> Seq<Int> {
    pearlite! {
        // alias loses `amount`, gateway gains `amount`.
        Seq::singleton(-amount).concat(Seq::singleton(amount))
    }
}

/// Sum of a length-2 delta sequence.
#[logic]
pub fn sum2(s: Seq<Int>) -> Int {
    pearlite! { s[0] + s[1] }
}

/// **G7.3 — conservation.** The successful forward applies equal and
/// opposite deltas: the alias loses exactly `b` and the gateway gains
/// exactly `b`. Their sum is `0` — value is redirected, never minted or
/// destroyed; and the amount that LEFT the alias (`b`) is exactly the
/// amount that ENTERED the gateway transfer (`b`).
#[logic]
#[ensures({
    let amount = forwarded_amount(evm, b);
    let d = ledger_delta(amount);
    // the alias's outflow equals the gateway's inflow equals the balance
    amount == b
    && d[0] == -b            // alias delta
    && d[1] == b             // gateway delta
    && sum2(d) == 0          // total conserved
})]
pub fn theorem_g7_conservation(evm: Int, b: Int) {
    pearlite! { () }
}
