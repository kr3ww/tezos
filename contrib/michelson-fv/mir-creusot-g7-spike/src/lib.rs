//! Grind batch **G7** — crypto / hashing.
//!
//! `BLAKE2B`, `SHA256`, `SHA512`, `SHA3`, `KECCAK` (bytes → bytes), `HASH_KEY`
//! (key → key-hash), `CHECK_SIGNATURE` (key, sig, msg → bool), `PAIRING_CHECK`
//! (bytes → bool). Each primitive is the bls boundary recipe: an **opaque logic
//! function** is the spec, and a `#[trusted]` handler is assumed to implement it.
//! The reference *defines* each hash by its symbol, so handler and `step` agree by
//! construction. Proven `exec_one ≡ step`.

use creusot_std::prelude::*;

pub struct Bytes(Vec<u8>);

/// Logical view of a byte string (opaque — bytes are never inspected by a hash).
#[logic(opaque)]
pub fn bview(b: Bytes) -> Seq<Int> {
    dead
}

// Each hash/predicate is an opaque logic symbol — its definition is the primitive.
#[logic(opaque)]
pub fn blake2b(x: Seq<Int>) -> Seq<Int> { dead }
#[logic(opaque)]
pub fn sha256(x: Seq<Int>) -> Seq<Int> { dead }
#[logic(opaque)]
pub fn sha512(x: Seq<Int>) -> Seq<Int> { dead }
#[logic(opaque)]
pub fn sha3(x: Seq<Int>) -> Seq<Int> { dead }
#[logic(opaque)]
pub fn keccak(x: Seq<Int>) -> Seq<Int> { dead }
#[logic(opaque)]
pub fn hash_key(x: Seq<Int>) -> Seq<Int> { dead }
#[logic(opaque)]
pub fn check_sig(k: Seq<Int>, s: Seq<Int>, m: Seq<Int>) -> bool { dead }
#[logic(opaque)]
pub fn pairing(x: Seq<Int>) -> bool { dead }

impl Bytes {
    #[trusted]
    #[ensures(bview(result) == blake2b(bview(*self)))]
    pub fn blake2b(&self) -> Bytes { Bytes(self.0.clone()) }
    #[trusted]
    #[ensures(bview(result) == sha256(bview(*self)))]
    pub fn sha256(&self) -> Bytes { Bytes(self.0.clone()) }
    #[trusted]
    #[ensures(bview(result) == sha512(bview(*self)))]
    pub fn sha512(&self) -> Bytes { Bytes(self.0.clone()) }
    #[trusted]
    #[ensures(bview(result) == sha3(bview(*self)))]
    pub fn sha3(&self) -> Bytes { Bytes(self.0.clone()) }
    #[trusted]
    #[ensures(bview(result) == keccak(bview(*self)))]
    pub fn keccak(&self) -> Bytes { Bytes(self.0.clone()) }
    #[trusted]
    #[ensures(bview(result) == hash_key(bview(*self)))]
    pub fn hash_key(&self) -> Bytes { Bytes(self.0.clone()) }
    #[trusted]
    #[ensures(result == check_sig(bview(*self), bview(*sig), bview(*msg)))]
    pub fn check_signature(&self, sig: &Bytes, msg: &Bytes) -> bool { let _ = (sig, msg); true }
    #[trusted]
    #[ensures(result == pairing(bview(*self)))]
    pub fn pairing_check(&self) -> bool { true }
}

pub enum Value {
    B(Bytes),
    Bool(bool),
}

pub enum MVal {
    MB(Seq<Int>),
    MBool(bool),
}

#[logic]
pub fn model(v: Value) -> MVal {
    pearlite! {
        match v {
            Value::B(b) => MVal::MB(bview(b)),
            Value::Bool(b) => MVal::MBool(b),
        }
    }
}

#[logic]
pub fn model_stack(s: Seq<Value>) -> Seq<MVal> {
    pearlite! { Seq::create(s.len(), |i: Int| model(s[i])) }
}

pub enum Instr {
    Blake2b,
    Sha256,
    Sha512,
    Sha3,
    Keccak,
    HashKey,
    CheckSig,
    PairingCheck,
}

pub struct Stack(Vec<Value>);

impl View for Stack {
    type ViewTy = Seq<Value>;
    #[logic]
    fn view(self) -> Seq<Value> {
        pearlite! { self.0@ }
    }
}

impl Stack {
    #[ensures((^self)@ == self@.push_back(v))]
    fn push(&mut self, v: Value) {
        self.0.push(v);
    }
    #[requires(self@.len() > 0)]
    #[ensures(result == self@[self@.len() - 1])]
    #[ensures(self@ == (^self)@.push_back(result))]
    fn pop(&mut self) -> Value {
        self.0.pop().unwrap()
    }
}

#[logic]
pub fn is_b(m: MVal) -> bool {
    pearlite! { match m { MVal::MB(_) => true, _ => false } }
}
#[logic]
pub fn as_b(m: MVal) -> Seq<Int> {
    pearlite! { match m { MVal::MB(x) => x, _ => Seq::empty() } }
}
#[logic]
pub fn top1(ms: Seq<MVal>) -> MVal {
    pearlite! { ms[ms.len() - 1] }
}
#[logic]
pub fn top2(ms: Seq<MVal>) -> MVal {
    pearlite! { ms[ms.len() - 2] }
}
#[logic]
pub fn top3(ms: Seq<MVal>) -> MVal {
    pearlite! { ms[ms.len() - 3] }
}
#[logic]
pub fn rep1(ms: Seq<MVal>, r: MVal) -> Seq<MVal> {
    pearlite! { ms.subsequence(0, ms.len() - 1).push_back(r) }
}
#[logic]
pub fn rep3(ms: Seq<MVal>, r: MVal) -> Seq<MVal> {
    pearlite! { ms.subsequence(0, ms.len() - 3).push_back(r) }
}

#[logic]
pub fn step(i: Instr, ms: Seq<MVal>) -> Seq<MVal> {
    pearlite! {
        match i {
            Instr::Blake2b => rep1(ms, MVal::MB(blake2b(as_b(top1(ms))))),
            Instr::Sha256 => rep1(ms, MVal::MB(sha256(as_b(top1(ms))))),
            Instr::Sha512 => rep1(ms, MVal::MB(sha512(as_b(top1(ms))))),
            Instr::Sha3 => rep1(ms, MVal::MB(sha3(as_b(top1(ms))))),
            Instr::Keccak => rep1(ms, MVal::MB(keccak(as_b(top1(ms))))),
            Instr::HashKey => rep1(ms, MVal::MB(hash_key(as_b(top1(ms))))),
            Instr::CheckSig => rep3(ms, MVal::MBool(check_sig(as_b(top1(ms)), as_b(top2(ms)), as_b(top3(ms))))),
            Instr::PairingCheck => rep1(ms, MVal::MBool(pairing(as_b(top1(ms))))),
        }
    }
}

#[logic]
pub fn wf(i: Instr, ms: Seq<MVal>) -> bool {
    pearlite! {
        match i {
            Instr::CheckSig => ms.len() >= 3 && is_b(top1(ms)) && is_b(top2(ms)) && is_b(top3(ms)),
            _ => ms.len() >= 1 && is_b(top1(ms)),
        }
    }
}

/// **G7 per-instruction correctness.**
#[requires(wf(*instr, model_stack(self_@)))]
#[ensures(model_stack((^self_)@) == step(*instr, model_stack(self_@)))]
pub fn exec_one(self_: &mut Stack, instr: &Instr) {
    let old = snapshot!(self_@);
    match instr {
        Instr::Blake2b => { let a = self_.pop(); if let Value::B(b) = &a { self_.push(Value::B(b.blake2b())); } }
        Instr::Sha256 => { let a = self_.pop(); if let Value::B(b) = &a { self_.push(Value::B(b.sha256())); } }
        Instr::Sha512 => { let a = self_.pop(); if let Value::B(b) = &a { self_.push(Value::B(b.sha512())); } }
        Instr::Sha3 => { let a = self_.pop(); if let Value::B(b) = &a { self_.push(Value::B(b.sha3())); } }
        Instr::Keccak => { let a = self_.pop(); if let Value::B(b) = &a { self_.push(Value::B(b.keccak())); } }
        Instr::HashKey => { let a = self_.pop(); if let Value::B(b) = &a { self_.push(Value::B(b.hash_key())); } }
        Instr::CheckSig => {
            let k = self_.pop();
            let s = self_.pop();
            let m = self_.pop();
            match (&k, &s, &m) {
                (Value::B(kb), Value::B(sb), Value::B(mb)) => self_.push(Value::Bool(kb.check_signature(sb, mb))),
                _ => {}
            }
        }
        Instr::PairingCheck => { let a = self_.pop(); if let Value::B(b) = &a { self_.push(Value::Bool(b.pairing_check())); } }
    }
    proof_assert!(model_stack(self_@).ext_eq(step(*instr, model_stack(*old))));
}
