//! Creusot spike — **arithmetic instructions** (`ADD`/`SUB`/`MUL`) over an
//! unbounded-integer (`BigInt`) value, the last modelling unknown.
//!
//! Michelson `int`/`nat` are *unbounded*, so the runtime uses `num_bigint::BigInt`.
//! That is the bignum boundary: model it as a `#[trusted]` type whose logical
//! value is a mathematical `Int` (`val(m): Int`), with the arithmetic primitives
//! `#[trusted]` and *assumed* to implement `Int` arithmetic (the axiom). This is
//! the same boundary recipe validated on `bls` — here on the value leaf.
//!
//! Value model: the real `TypedValue` shape (`Int(Mint)` / `Bool` / `Unit` /
//! `Pair(Box, Box)`), with a **recursive** logic mirror `model(TypedValue) -> MVal`
//! (accepted: recursion through `Box` is structurally decreasing). `ADD`/`SUB`/`MUL`
//! are proven `exec_one ≡ step` against `Int` arithmetic on the model.
//!
//! `Mint` wraps `i128` only so the spike *runs*; every logical fact about it goes
//! through the `#[trusted]` `val`/`add`/`sub`/`mul` axioms — `i128` overflow is
//! irrelevant (the real type is `BigInt`, which satisfies the axioms exactly).

use creusot_std::prelude::*;

/// Stand-in for `num_bigint::BigInt`: a `#[trusted]` bignum whose logical value
/// is a mathematical `Int`.
pub struct Mint(i128);

/// The mathematical value of a bignum — abstract (trusted boundary).
#[trusted]
#[logic]
pub fn val(m: Mint) -> Int {
    pearlite! { m.0@ }
}

impl Mint {
    #[trusted]
    #[ensures(val(result) == val(*self) + val(*other))]
    pub fn add(&self, other: &Mint) -> Mint {
        Mint(self.0 + other.0)
    }

    #[trusted]
    #[ensures(val(result) == val(*self) - val(*other))]
    pub fn sub(&self, other: &Mint) -> Mint {
        Mint(self.0 - other.0)
    }

    #[trusted]
    #[ensures(val(result) == val(*self) * val(*other))]
    pub fn mul(&self, other: &Mint) -> Mint {
        Mint(self.0 * other.0)
    }
}

pub enum TypedValue {
    Int(Mint),
    Bool(bool),
    Unit,
    Pair(Box<TypedValue>, Box<TypedValue>),
}

/// Denotational mirror (logic-only). The bignum leaf becomes a mathematical `Int`.
pub enum MVal {
    MInt(Int),
    MBool(bool),
    MUnit,
    MPair(Box<MVal>, Box<MVal>),
}

/// `model(v)` — recursive through `Box` (structurally decreasing, no `#[variant]`).
#[logic]
pub fn model(v: TypedValue) -> MVal {
    pearlite! {
        match v {
            TypedValue::Int(m) => MVal::MInt(val(m)),
            TypedValue::Bool(b) => MVal::MBool(b),
            TypedValue::Unit => MVal::MUnit,
            TypedValue::Pair(l, r) => MVal::MPair(Box::new(model(*l)), Box::new(model(*r))),
        }
    }
}

#[logic]
pub fn model_stack(s: Seq<TypedValue>) -> Seq<MVal> {
    pearlite! { Seq::create(s.len(), |i: Int| model(s[i])) }
}

pub enum Instr {
    Add,
    Sub,
    Mul,
}

pub struct Stack(Vec<TypedValue>);

impl View for Stack {
    type ViewTy = Seq<TypedValue>;
    #[logic]
    fn view(self) -> Seq<TypedValue> {
        pearlite! { self.0@ }
    }
}

impl Stack {
    #[ensures((^self)@ == self@.push_back(v))]
    fn push(&mut self, v: TypedValue) {
        self.0.push(v);
    }

    #[requires(self@.len() > 0)]
    #[ensures(result == self@[self@.len() - 1])]
    #[ensures(self@ == (^self)@.push_back(result))]
    fn pop(&mut self) -> TypedValue {
        self.0.pop().unwrap()
    }
}

// --- reference semantics over the value denotation -------------------------

#[logic]
pub fn is_int(m: MVal) -> bool {
    pearlite! { match m { MVal::MInt(_) => true, _ => false } }
}

/// The mathematical value of an `MInt` (0 off the `MInt` case — never hit under `wf`).
#[logic]
pub fn as_int(m: MVal) -> Int {
    pearlite! { match m { MVal::MInt(n) => n, _ => 0 } }
}

/// `ADD`: `a : b : S -> (a + b) : S` (top is `a`).
#[logic]
pub fn step_add(ms: Seq<MVal>) -> Seq<MVal> {
    pearlite! {
        ms.subsequence(0, ms.len() - 2)
          .push_back(MVal::MInt(as_int(ms[ms.len() - 1]) + as_int(ms[ms.len() - 2])))
    }
}

/// `SUB`: `a : b : S -> (a - b) : S`.
#[logic]
pub fn step_sub(ms: Seq<MVal>) -> Seq<MVal> {
    pearlite! {
        ms.subsequence(0, ms.len() - 2)
          .push_back(MVal::MInt(as_int(ms[ms.len() - 1]) - as_int(ms[ms.len() - 2])))
    }
}

/// `MUL`: `a : b : S -> (a * b) : S`.
#[logic]
pub fn step_mul(ms: Seq<MVal>) -> Seq<MVal> {
    pearlite! {
        ms.subsequence(0, ms.len() - 2)
          .push_back(MVal::MInt(as_int(ms[ms.len() - 1]) * as_int(ms[ms.len() - 2])))
    }
}

#[logic]
pub fn wf(i: Instr, ms: Seq<MVal>) -> bool {
    pearlite! {
        ms.len() >= 2 && is_int(ms[ms.len() - 1]) && is_int(ms[ms.len() - 2])
        && match i { Instr::Add => true, Instr::Sub => true, Instr::Mul => true }
    }
}

#[logic]
pub fn step(i: Instr, ms: Seq<MVal>) -> Seq<MVal> {
    pearlite! {
        match i {
            Instr::Add => step_add(ms),
            Instr::Sub => step_sub(ms),
            Instr::Mul => step_mul(ms),
        }
    }
}

/// **Per-instruction correctness** of the arithmetic handlers against `Int` arithmetic.
#[requires(wf(*instr, model_stack(self_@)))]
#[ensures(model_stack((^self_)@) == step(*instr, model_stack(self_@)))]
pub fn exec_one(self_: &mut Stack, instr: &Instr) {
    let old = snapshot!(self_@);
    let a = self_.pop();
    let b = self_.pop();
    let c = match instr {
        Instr::Add => arith_add(&a, &b),
        Instr::Sub => arith_sub(&a, &b),
        Instr::Mul => arith_mul(&a, &b),
    };
    self_.push(c);
    proof_assert!(model_stack(self_@).ext_eq(step(*instr, model_stack(*old))));
}

// The lifted handler bodies: pattern out the two `Int`s, run the bignum op,
// re-wrap. `wf` guarantees both are `Int`, so the `_` arms are unreachable.
#[requires(is_int(model(*a)) && is_int(model(*b)))]
#[ensures(model(result) == MVal::MInt(as_int(model(*a)) + as_int(model(*b))))]
fn arith_add(a: &TypedValue, b: &TypedValue) -> TypedValue {
    match (a, b) {
        (TypedValue::Int(x), TypedValue::Int(y)) => TypedValue::Int(x.add(y)),
        _ => TypedValue::Unit,
    }
}

#[requires(is_int(model(*a)) && is_int(model(*b)))]
#[ensures(model(result) == MVal::MInt(as_int(model(*a)) - as_int(model(*b))))]
fn arith_sub(a: &TypedValue, b: &TypedValue) -> TypedValue {
    match (a, b) {
        (TypedValue::Int(x), TypedValue::Int(y)) => TypedValue::Int(x.sub(y)),
        _ => TypedValue::Unit,
    }
}

#[requires(is_int(model(*a)) && is_int(model(*b)))]
#[ensures(model(result) == MVal::MInt(as_int(model(*a)) * as_int(model(*b))))]
fn arith_mul(a: &TypedValue, b: &TypedValue) -> TypedValue {
    match (a, b) {
        (TypedValue::Int(x), TypedValue::Int(y)) => TypedValue::Int(x.mul(y)),
        _ => TypedValue::Unit,
    }
}
