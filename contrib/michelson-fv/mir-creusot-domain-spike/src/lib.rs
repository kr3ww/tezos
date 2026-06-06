//! Creusot spike — **domain / blockchain instructions** (`AMOUNT`/`BALANCE`/
//! `NOW`/`SENDER`/`SOURCE`/`SELF_ADDRESS`/`CONTRACT`/`TRANSFER_TOKENS`).
//!
//! These read or act on the *execution context* (the host): the amount sent, the
//! current balance, the timestamp, the caller, etc. — exactly the "context"
//! Mi-Cho-Coq omits. Model the context as an **abstract host** (a trait with logic
//! views), thread it explicitly, and prove each instruction returns the host's
//! value / records the right effect. The last instruction *class*.
//!
//! `CONTRACT` (address → optional typed contract handle) and `TRANSFER_TOKENS`
//! (emit an internal operation) are the interesting ones: the first is a partial
//! host lookup, the second appends to an output operation list — both proven
//! against the host model.

use creusot_std::prelude::*;

/// Abstract execution context (the host / blockchain state at call time).
pub trait Context {
    #[logic]
    fn amount(self) -> Int; // mutez sent with the call
    #[logic]
    fn balance(self) -> Int; // contract balance
    #[logic]
    fn now(self) -> Int; // block timestamp
    #[logic]
    fn sender(self) -> Int; // immediate caller (address id)
    #[logic]
    fn source(self) -> Int; // transaction originator
    #[logic]
    fn self_address(self) -> Int; // this contract
    /// Whether `addr` is a contract that accepts the expected parameter type.
    #[logic]
    fn is_contract(self, addr: Int) -> bool;

    #[ensures(result@ == self.amount())]
    fn read_amount(&self) -> i64;
    #[ensures(result@ == self.balance())]
    fn read_balance(&self) -> i64;
    #[ensures(result@ == self.now())]
    fn read_now(&self) -> i64;
    #[ensures(result@ == self.sender())]
    fn read_sender(&self) -> i64;
    #[ensures(result@ == self.source())]
    fn read_source(&self) -> i64;
    #[ensures(result@ == self.self_address())]
    fn read_self(&self) -> i64;
    #[ensures(result == self.is_contract(addr@))]
    fn lookup_contract(&self, addr: i64) -> bool;
}

/// An emitted internal operation (here: a transfer of `amount` mutez to `dest`).
pub struct Operation {
    pub dest: i64,
    pub amount: i64,
}

/// `AMOUNT` — push the mutez sent with the call.
#[ensures(result@ == ctx.amount())]
pub fn amount(ctx: &impl Context) -> i64 {
    ctx.read_amount()
}

/// `BALANCE` — push the current contract balance.
#[ensures(result@ == ctx.balance())]
pub fn balance(ctx: &impl Context) -> i64 {
    ctx.read_balance()
}

/// `NOW` — push the block timestamp.
#[ensures(result@ == ctx.now())]
pub fn now(ctx: &impl Context) -> i64 {
    ctx.read_now()
}

/// `SENDER` — push the immediate caller.
#[ensures(result@ == ctx.sender())]
pub fn sender(ctx: &impl Context) -> i64 {
    ctx.read_sender()
}

/// `SOURCE` — push the transaction originator.
#[ensures(result@ == ctx.source())]
pub fn source(ctx: &impl Context) -> i64 {
    ctx.read_source()
}

/// `SELF_ADDRESS` — push this contract's address.
#[ensures(result@ == ctx.self_address())]
pub fn self_address(ctx: &impl Context) -> i64 {
    ctx.read_self()
}

/// `CONTRACT` — turn an address into `Some(handle)` iff the host says it is a
/// contract of the expected type, else `None`. A partial host lookup.
#[ensures(result == None ==> !ctx.is_contract(addr@))]
#[ensures(forall<a: i64> result == Some(a) ==> ctx.is_contract(addr@) && a@ == addr@)]
pub fn contract(ctx: &impl Context, addr: i64) -> Option<i64> {
    if ctx.lookup_contract(addr) {
        Some(addr)
    } else {
        None
    }
}

/// `TRANSFER_TOKENS` — emit an internal operation transferring `amount` to a
/// contract `dest`, appending it to the output operation list. The emitted op
/// carries exactly the requested destination and amount, and only the tail grows.
#[ensures((^ops)@ == ops@.push_back(Operation { dest, amount: amt }))]
pub fn transfer_tokens(ops: &mut Vec<Operation>, dest: i64, amt: i64) {
    ops.push(Operation { dest, amount: amt });
}

// --- a law combining several context reads ---------------------------------

/// Sanity law: `AMOUNT` followed by `BALANCE` reads exactly the host's two values,
/// independent of each other — a tiny program over the context.
#[ensures(result.0@ == ctx.amount() && result.1@ == ctx.balance())]
pub fn amount_then_balance(ctx: &impl Context) -> (i64, i64) {
    let a = amount(ctx);
    let b = balance(ctx);
    (a, b)
}

/// Law: after `TRANSFER_TOKENS`, the emitted op is retrievable at the tail with
/// exactly the requested destination and amount.
#[requires(ops@.len() < 1000)]
#[ensures((^ops)@.len() == ops@.len() + 1)]
#[ensures((^ops)@[(^ops)@.len() - 1].dest@ == dest@)]
#[ensures((^ops)@[(^ops)@.len() - 1].amount@ == amt@)]
pub fn transfer_records_effect(ops: &mut Vec<Operation>, dest: i64, amt: i64) {
    transfer_tokens(ops, dest, amt);
}
