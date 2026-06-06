//! **G20 — serialisation + empty-set: `PACK` / `UNPACK` / `EMPTY_SET`** (`exec_one ≡ step`).
//!
//! The genuinely-remaining real instructions (in the grind *plan* but never in the
//! grind *log*):
//!   * `PACK` — `'a -> bytes`: serialise ANY value (`encode_for_pack`);
//!   * `UNPACK ty` — `bytes -> option 'a`: deserialise + typecheck, **may fail**
//!     (→ `option`);
//!   * `EMPTY_SET` — `-> set 'a`: nullary constructor (no pop).
//!
//! Real bodies from `interpreter.rs`: `I::Pack => { let v = pop!(); … encode …;
//! stack.push(V::Bytes(encoded)) }`, `I::Unpack(ty) => { let bytes = pop!(V::Bytes);
//! … decode+typecheck …; stack.push(V::new_option(try_unpack())) }`.
//!
//! SURGERY / modelling: gas → dropped; `encode_for_pack` / `decode_packed` =
//! **deterministic oracles** (`#[trusted]` boundaries with `#[ensures]` tying them to
//! logic oracle functions — serialisation is exactly the crypto/`bls` recipe on a
//! data leaf). The proven-non-trusted content is the instruction *wiring*: PACK
//! pops one value and pushes the `bytes`; UNPACK pops the `bytes` and pushes the
//! `option` in the right shape; EMPTY_SET pushes without popping.

use creusot_std::prelude::*;

pub enum Value {
    Unit,
    Bytes(i64),
    SetEmpty,                       // the empty set (content irrelevant here)
    OptionV(Option<Box<Value>>),
}

pub enum Instr { Pack, Unpack, EmptySet }

// === serialisation oracles (deterministic logic views of the trusted boundary) ===

// Genuine UNINTERPRETED oracles (`#[logic(opaque)]` + `dead`, the crypto-leaf idiom).
// The proof certifies the PACK/UNPACK wiring against an ARBITRARY serialiser — it
// says nothing about the actual encoding, round-trip, or unpack's typecheck. (Audit
// fix: these were concrete toy functions, and `encode_pack`'s stub body even
// contradicted its own ensures; opacity makes the boundary honest.)
#[logic(opaque)]
pub fn pack_oracle(v: Value) -> i64 { dead }
#[logic(opaque)]
pub fn unpack_oracle(b: i64) -> Option<Value> { dead }

// === reference semantics ======================================================

#[logic]
pub fn step(i: Instr, stk: Seq<Value>) -> Seq<Value> {
    pearlite! {
        match i {
            // EMPTY_SET: nullary — pushes without popping.
            Instr::EmptySet => stk.push_back(Value::SetEmpty),
            Instr::Pack => {
                let s = stk.subsequence(0, stk.len() - 1);
                s.push_back(Value::Bytes(pack_oracle(stk[stk.len() - 1])))
            }
            Instr::Unpack => {
                let s = stk.subsequence(0, stk.len() - 1);
                match stk[stk.len() - 1] {
                    Value::Bytes(b) => s.push_back(Value::OptionV(match unpack_oracle(b) {
                        Some(v) => Some(Box::new(v)),
                        None => None,
                    })),
                    _ => stk,
                }
            }
        }
    }
}

/// Well-formedness: PACK needs any value; UNPACK needs `bytes`; EMPTY_SET needs nothing.
#[logic]
pub fn wf(i: Instr, stk: Seq<Value>) -> bool {
    pearlite! {
        match i {
            Instr::EmptySet => true,
            Instr::Pack => stk.len() >= 1,
            Instr::Unpack => stk.len() >= 1
                && match stk[stk.len() - 1] { Value::Bytes(_) => true, _ => false },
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

/// `encode_for_pack`: the real serialiser, `#[trusted]` with the oracle ensures.
#[trusted]
#[ensures(result == pack_oracle(v))]
fn encode_pack(v: Value) -> i64 { let _ = v; 0 }

/// `decode_packed` + `typecheck_value`: the real deserialiser (may fail → `Option`).
#[trusted]
#[ensures(result == unpack_oracle(b))]
fn decode_unpack(b: i64) -> Option<Value> { let _ = b; None }

/// **The theorem:** the real handler bodies refine `step` for the 3 instructions.
#[requires(wf(*i, stack@))]
#[ensures((^stack)@ == step(*i, stack@))]
pub fn exec_one(i: &Instr, stack: &mut Stack) {
    match i {
        Instr::EmptySet => {
            stack.push(Value::SetEmpty);
        }
        Instr::Pack => {
            let v = stack.pop();
            let bytes = encode_pack(v);
            stack.push(Value::Bytes(bytes));
        }
        Instr::Unpack => {
            let b = match stack.pop() { Value::Bytes(b) => b, _ => return };
            match decode_unpack(b) {
                Some(v) => stack.push(Value::OptionV(Some(Box::new(v)))),
                None => stack.push(Value::OptionV(None)),
            }
        }
    }
}
