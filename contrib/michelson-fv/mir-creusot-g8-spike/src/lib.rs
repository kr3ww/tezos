//! Grind batch **G8** — domain / context completion.
//!
//! The remaining blockchain-context instructions, on the abstract host trait
//! (recipe from `../mir-creusot-domain-spike`): pure reads
//! (`CHAIN_ID`/`LEVEL`/`TOTAL_VOTING_POWER`/`MIN_BLOCK_TIME`), a host lookup
//! (`VOTING_POWER`), a value projection (`ADDRESS`, `IMPLICIT_ACCOUNT`, `SELF`),
//! and two operation-emitting effects (`SET_DELEGATE`, `CREATE_CONTRACT`).

use creusot_std::prelude::*;

pub trait Context {
    #[logic]
    fn chain_id(self) -> Int;
    #[logic]
    fn level(self) -> Int;
    #[logic]
    fn total_voting_power(self) -> Int;
    #[logic]
    fn min_block_time(self) -> Int;
    #[logic]
    fn self_addr(self) -> Int;
    /// staking power of a key-hash
    #[logic]
    fn voting_power(self, kh: Int) -> Int;

    #[ensures(result@ == self.chain_id())]
    fn read_chain_id(&self) -> i64;
    #[ensures(result@ == self.level())]
    fn read_level(&self) -> i64;
    #[ensures(result@ == self.total_voting_power())]
    fn read_total_voting_power(&self) -> i64;
    #[ensures(result@ == self.min_block_time())]
    fn read_min_block_time(&self) -> i64;
    #[ensures(result@ == self.self_addr())]
    fn read_self(&self) -> i64;
    #[ensures(result@ == self.voting_power(kh@))]
    fn read_voting_power(&self, kh: i64) -> i64;
}

/// An emitted internal operation.
pub enum Operation {
    /// `SET_DELEGATE`: set/clear the contract's delegate (None = unset).
    SetDelegate(Option<i64>),
    /// `CREATE_CONTRACT`: originate a new contract with initial balance + storage.
    Origination { balance: i64, storage: i64, addr: i64 },
}

/// `CHAIN_ID` / `LEVEL` / `TOTAL_VOTING_POWER` / `MIN_BLOCK_TIME` — pure reads.
#[ensures(result@ == ctx.chain_id())]
pub fn chain_id(ctx: &impl Context) -> i64 {
    ctx.read_chain_id()
}
#[ensures(result@ == ctx.level())]
pub fn level(ctx: &impl Context) -> i64 {
    ctx.read_level()
}
#[ensures(result@ == ctx.total_voting_power())]
pub fn total_voting_power(ctx: &impl Context) -> i64 {
    ctx.read_total_voting_power()
}
#[ensures(result@ == ctx.min_block_time())]
pub fn min_block_time(ctx: &impl Context) -> i64 {
    ctx.read_min_block_time()
}

/// `VOTING_POWER`: `key_hash -> nat` host lookup.
#[ensures(result@ == ctx.voting_power(kh@))]
pub fn voting_power(ctx: &impl Context, kh: i64) -> i64 {
    ctx.read_voting_power(kh)
}

/// `SELF_ADDRESS` / `SELF`: this contract's address.
#[ensures(result@ == ctx.self_addr())]
pub fn self_address(ctx: &impl Context) -> i64 {
    ctx.read_self()
}

/// `ADDRESS`: extract the address out of a contract handle (here: identity on the
/// address id carried by the handle).
#[ensures(result == handle)]
pub fn address(handle: i64) -> i64 {
    handle
}

/// `IMPLICIT_ACCOUNT`: a key-hash denotes the implicit contract at the same id.
#[ensures(result == kh)]
pub fn implicit_account(kh: i64) -> i64 {
    kh
}

/// `SET_DELEGATE`: emit a delegate-change operation carrying exactly the argument.
#[ensures((^ops)@ == ops@.push_back(Operation::SetDelegate(delegate)))]
pub fn set_delegate(ops: &mut Vec<Operation>, delegate: Option<i64>) {
    ops.push(Operation::SetDelegate(delegate));
}

/// `CREATE_CONTRACT`: emit an origination carrying the requested balance/storage and
/// return the fresh address; the op records the same address.
#[ensures((^ops)@ == ops@.push_back(Operation::Origination { balance, storage, addr }))]
#[ensures(result == addr)]
pub fn create_contract(ops: &mut Vec<Operation>, balance: i64, storage: i64, addr: i64) -> i64 {
    ops.push(Operation::Origination { balance, storage, addr });
    addr
}

// --- a composite law: emitted operations are retrievable in order --------------

#[requires(ops@.len() < 1000)]
#[ensures((^ops)@.len() == ops@.len() + 2)]
#[ensures(match (^ops)@[(^ops)@.len() - 2] { Operation::SetDelegate(_) => true, _ => false })]
#[ensures(match (^ops)@[(^ops)@.len() - 1] { Operation::Origination { .. } => true, _ => false })]
pub fn two_effects_in_order(ops: &mut Vec<Operation>, d: Option<i64>, addr: i64) {
    set_delegate(ops, d);
    let _ = create_contract(ops, 0, 0, addr);
}
