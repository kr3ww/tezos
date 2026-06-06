//! **G19 — address ops + bytes/nat coercions** (`exec_one ≡ step`).
//!
//! The last uncovered real instructions (Tezos X / Michelson-interface additions):
//!   * `ISIMPLICIT_ACCOUNT` — `Address -> option key_hash` (Some iff the address is
//!     an implicit account): a **structural** inspection of the address hash;
//!   * `INDEX_ADDRESS` — `Address -> nat`, a **total** host lookup;
//!   * `GET_ADDRESS_INDEX` — `Address -> option nat`, a **partial** host lookup;
//!   * `NAT` (`Bytes -> nat`) and `BYTES` (`Nat -> bytes`) — the bytes↔nat coercions.
//!
//! Real bodies from `interpreter.rs` (e.g. `I::IsImplicitAccount => { let addr =
//! pop!(V::Address); stack.push(new_option(match addr.hash { Implicit(k) =>
//! Some(KeyHash(k)), _ => None })) }`).
//!
//! SURGERY / modelling: gas → dropped; the host context (`index_address`,
//! `get_address_index`) and the bytes↔nat serialisation are **deterministic oracles**
//! — `#[trusted]` executable boundaries whose `#[ensures]` tie them to logic oracle
//! functions (the domain-spike abstraction; the instruction *wiring* is what is
//! proven non-trusted: pop the address/number, call the oracle, wrap the result in
//! the right `option`/`nat`/`bytes` shape on the stack).

use creusot_std::prelude::*;

/// An address hash: implicit (carries a key hash) or originated.
pub enum AddrHash { Implicit(i64), Originated(i64) }

pub enum Value {
    Nat(i64),
    Bytes(i64),            // opaque payload (content irrelevant to the wiring proof)
    Address(AddrHash),
    KeyHash(i64),
    OptionV(Option<Box<Value>>),
}

pub enum Instr { IsImplicitAccount, IndexAddress, GetAddressIndex, NatOfBytes, BytesOfNat }

// === host / coercion oracles (deterministic logic views of the trusted boundary) ===

// These are genuine UNINTERPRETED oracles (`#[logic(opaque)]` + `dead`, the same
// idiom as the crypto leaves in g7/bls). The proof certifies the instruction wiring
// against an ARBITRARY host indexer / coercion — it does not (and must not) pretend
// to know the host's indexing algorithm or the byte↔nat encoding. (Audit fix: these
// were previously concrete toy functions, which made `exec_one ≡ step` certify the
// wiring against a fake reference.)
#[logic(opaque)]
pub fn host_index(h: AddrHash) -> i64 { dead }
#[logic(opaque)]
pub fn host_get_index(h: AddrHash) -> Option<i64> { dead }
#[logic(opaque)]
pub fn nat_of_bytes(b: i64) -> i64 { dead }
#[logic(opaque)]
pub fn bytes_of_nat(n: i64) -> i64 { dead }

// === reference semantics ======================================================

#[logic]
pub fn is_implicit_result(h: AddrHash) -> Value {
    pearlite! {
        match h {
            AddrHash::Implicit(k) => Value::OptionV(Some(Box::new(Value::KeyHash(k)))),
            AddrHash::Originated(_) => Value::OptionV(None),
        }
    }
}

/// `step`: the per-instruction reference. Pops one value from the top, pushes one.
#[logic]
pub fn step(i: Instr, stk: Seq<Value>) -> Seq<Value> {
    pearlite! {
        let s = stk.subsequence(0, stk.len() - 1);
        let top = stk[stk.len() - 1];
        match i {
            Instr::IsImplicitAccount => match top {
                Value::Address(h) => s.push_back(is_implicit_result(h)),
                _ => stk,
            },
            Instr::IndexAddress => match top {
                Value::Address(h) => s.push_back(Value::Nat(host_index(h))),
                _ => stk,
            },
            Instr::GetAddressIndex => match top {
                Value::Address(h) => s.push_back(Value::OptionV(match host_get_index(h) {
                    Some(n) => Some(Box::new(Value::Nat(n))),
                    None => None,
                })),
                _ => stk,
            },
            Instr::NatOfBytes => match top {
                Value::Bytes(b) => s.push_back(Value::Nat(nat_of_bytes(b))),
                _ => stk,
            },
            Instr::BytesOfNat => match top {
                Value::Nat(n) => s.push_back(Value::Bytes(bytes_of_nat(n))),
                _ => stk,
            },
        }
    }
}

/// Well-formedness: the top is the value variant the instruction consumes.
#[logic]
pub fn wf(i: Instr, stk: Seq<Value>) -> bool {
    pearlite! {
        stk.len() >= 1
        && match i {
            Instr::IsImplicitAccount => match stk[stk.len() - 1] { Value::Address(_) => true, _ => false },
            Instr::IndexAddress => match stk[stk.len() - 1] { Value::Address(_) => true, _ => false },
            Instr::GetAddressIndex => match stk[stk.len() - 1] { Value::Address(_) => true, _ => false },
            Instr::NatOfBytes => match stk[stk.len() - 1] { Value::Bytes(_) => true, _ => false },
            Instr::BytesOfNat => match stk[stk.len() - 1] { Value::Nat(_) => true, _ => false },
        }
    }
}

// === executable ===============================================================

pub struct Stack(Vec<Value>);
impl View for Stack {
    type ViewTy = Seq<Value>;
    #[logic]
    fn view(self) -> Seq<Value> { pearlite! { self.0@ } }
}
impl Stack {
    #[ensures((^self)@ == self@.push_back(v))]
    fn push(&mut self, v: Value) { self.0.push(v); }
    #[requires(self@.len() > 0)]
    #[ensures(result == self@[self@.len() - 1])]
    #[ensures(self@ == (^self)@.push_back(result))]
    fn pop(&mut self) -> Value { self.0.pop().unwrap() }
}

/// Host context: the real RPC/storage boundary, `#[trusted]` with the oracle ensures.
pub struct Ctx;
impl Ctx {
    // Trusted boundary: the real impl is the production RPC/storage host; here only
    // the (now opaque) oracle `#[ensures]` is assumed. Bodies are inert stubs.
    #[trusted]
    #[ensures(result == host_index(*h))]
    fn index_address(&self, h: &AddrHash) -> i64 { let _ = h; 0 }
    #[trusted]
    #[ensures(result == host_get_index(*h))]
    fn get_address_index(&self, h: &AddrHash) -> Option<i64> { let _ = h; None }
}

#[trusted]
#[ensures(result == nat_of_bytes(b))]
fn coerce_nat_of_bytes(b: i64) -> i64 { let _ = b; 0 }
#[trusted]
#[ensures(result == bytes_of_nat(n))]
fn coerce_bytes_of_nat(n: i64) -> i64 { let _ = n; 0 }

/// **The theorem:** the real handler bodies refine `step` for the 5 instructions.
#[requires(wf(*i, stack@))]
#[ensures((^stack)@ == step(*i, stack@))]
pub fn exec_one(i: &Instr, ctx: &Ctx, stack: &mut Stack) {
    let old = snapshot!(stack@);
    match i {
        Instr::IsImplicitAccount => {
            let h = match stack.pop() { Value::Address(h) => h, _ => return };
            match h {
                AddrHash::Implicit(k) => stack.push(Value::OptionV(Some(Box::new(Value::KeyHash(k))))),
                AddrHash::Originated(_) => stack.push(Value::OptionV(None)),
            }
        }
        Instr::IndexAddress => {
            let h = match stack.pop() { Value::Address(h) => h, _ => return };
            let idx = ctx.index_address(&h);
            stack.push(Value::Nat(idx));
        }
        Instr::GetAddressIndex => {
            let h = match stack.pop() { Value::Address(h) => h, _ => return };
            match ctx.get_address_index(&h) {
                Some(n) => stack.push(Value::OptionV(Some(Box::new(Value::Nat(n))))),
                None => stack.push(Value::OptionV(None)),
            }
        }
        Instr::NatOfBytes => {
            let b = match stack.pop() { Value::Bytes(b) => b, _ => return };
            stack.push(Value::Nat(coerce_nat_of_bytes(b)));
        }
        Instr::BytesOfNat => {
            let n = match stack.pop() { Value::Nat(n) => n, _ => return };
            stack.push(Value::Bytes(coerce_bytes_of_nat(n)));
        }
    }
    let _ = old;
}
