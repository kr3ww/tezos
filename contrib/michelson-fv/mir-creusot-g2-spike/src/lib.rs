//! Grind batch **G2** — hard numerics.
//!
//! `EDIV` (Euclidean division → `option (pair int int)`), `LSL`/`LSR` (shifts via
//! `pow2`), bitwise `AND`/`OR`/`XOR` on nat, and `NOT` on int. Three modelling
//! styles, all already in the toolbox:
//! - `EDIV` and `NOT` have **closed forms** (`div_euclid`/`rem_euclid`; `-a-1`),
//!   proven exactly.
//! - `LSL`/`LSR` use `pow2` and bitwise `AND`/`OR`/`XOR` use `band`/`bor`/`bxor`
//!   as **opaque logic functions** — the reference *defines* the op by that symbol
//!   (like a hash), so `step` and the `#[trusted]` handler agree by construction.

use creusot_std::prelude::*;

pub struct Mint(i128);

#[trusted]
#[logic]
pub fn val(m: Mint) -> Int {
    pearlite! { m.0@ }
}

/// `2^n` — opaque (the reference for shifts).
#[logic(opaque)]
pub fn pow2(n: Int) -> Int {
    dead
}
/// Bitwise ops on naturals — opaque (the reference defines the op by the symbol).
#[logic(opaque)]
pub fn band(a: Int, b: Int) -> Int {
    dead
}
#[logic(opaque)]
pub fn bor(a: Int, b: Int) -> Int {
    dead
}
#[logic(opaque)]
pub fn bxor(a: Int, b: Int) -> Int {
    dead
}

impl Mint {
    /// `EDIV`: `None` iff divisor is 0, else `Some(quotient, remainder)` Euclidean.
    #[trusted]
    #[ensures(match result {
        None => val(*other) == 0,
        Some((q, r)) =>
            val(*other) != 0
            && val(q) == val(*self).div_euclid(val(*other))
            && val(r) == val(*self).rem_euclid(val(*other)),
    })]
    pub fn ediv(&self, other: &Mint) -> Option<(Mint, Mint)> {
        if other.0 == 0 {
            None
        } else {
            Some((Mint(self.0.div_euclid(other.0)), Mint(self.0.rem_euclid(other.0))))
        }
    }

    #[trusted]
    #[ensures(val(result) == val(*self) * pow2(val(*shift)))]
    pub fn lsl(&self, shift: &Mint) -> Mint {
        Mint(self.0 << shift.0)
    }
    #[trusted]
    #[ensures(val(result) == val(*self).div_euclid(pow2(val(*shift))))]
    pub fn lsr(&self, shift: &Mint) -> Mint {
        Mint(self.0 >> shift.0)
    }
    #[trusted]
    #[ensures(val(result) == band(val(*self), val(*other)))]
    pub fn band(&self, other: &Mint) -> Mint {
        Mint(self.0 & other.0)
    }
    #[trusted]
    #[ensures(val(result) == bor(val(*self), val(*other)))]
    pub fn bor(&self, other: &Mint) -> Mint {
        Mint(self.0 | other.0)
    }
    #[trusted]
    #[ensures(val(result) == bxor(val(*self), val(*other)))]
    pub fn bxor(&self, other: &Mint) -> Mint {
        Mint(self.0 ^ other.0)
    }
    /// `NOT` on int: `-a - 1` (bitwise complement on two's-complement integers).
    #[trusted]
    #[ensures(val(result) == -val(*self) - 1)]
    pub fn lnot(&self) -> Mint {
        Mint(-self.0 - 1)
    }
}

pub enum TypedValue {
    Int(Mint),
    Bool(bool),
    Unit,
    Pair(Box<TypedValue>, Box<TypedValue>),
    None_,
    Some_(Box<TypedValue>),
}

pub enum MVal {
    MInt(Int),
    MBool(bool),
    MUnit,
    MPair(Box<MVal>, Box<MVal>),
    MNone,
    MSome(Box<MVal>),
}

#[logic]
pub fn model(v: TypedValue) -> MVal {
    pearlite! {
        match v {
            TypedValue::Int(m) => MVal::MInt(val(m)),
            TypedValue::Bool(b) => MVal::MBool(b),
            TypedValue::Unit => MVal::MUnit,
            TypedValue::Pair(l, r) => MVal::MPair(Box::new(model(*l)), Box::new(model(*r))),
            TypedValue::None_ => MVal::MNone,
            TypedValue::Some_(x) => MVal::MSome(Box::new(model(*x))),
        }
    }
}

#[logic]
pub fn model_stack(s: Seq<TypedValue>) -> Seq<MVal> {
    pearlite! { Seq::create(s.len(), |i: Int| model(s[i])) }
}

pub enum Instr {
    Ediv,
    Lsl,
    Lsr,
    AndNat,
    OrNat,
    XorNat,
    NotInt,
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

#[logic]
pub fn is_int(m: MVal) -> bool {
    pearlite! { match m { MVal::MInt(_) => true, _ => false } }
}
#[logic]
pub fn as_int(m: MVal) -> Int {
    pearlite! { match m { MVal::MInt(n) => n, _ => 0 } }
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
pub fn rep1(ms: Seq<MVal>, r: MVal) -> Seq<MVal> {
    pearlite! { ms.subsequence(0, ms.len() - 1).push_back(r) }
}
#[logic]
pub fn rep2(ms: Seq<MVal>, r: MVal) -> Seq<MVal> {
    pearlite! { ms.subsequence(0, ms.len() - 2).push_back(r) }
}

#[logic]
pub fn step(i: Instr, ms: Seq<MVal>) -> Seq<MVal> {
    pearlite! {
        match i {
            Instr::Ediv => rep2(ms, if as_int(top2(ms)) == 0 {
                MVal::MNone
            } else {
                MVal::MSome(Box::new(MVal::MPair(
                    Box::new(MVal::MInt(as_int(top1(ms)).div_euclid(as_int(top2(ms))))),
                    Box::new(MVal::MInt(as_int(top1(ms)).rem_euclid(as_int(top2(ms))))),
                )))
            }),
            Instr::Lsl => rep2(ms, MVal::MInt(as_int(top1(ms)) * pow2(as_int(top2(ms))))),
            Instr::Lsr => rep2(ms, MVal::MInt(as_int(top1(ms)).div_euclid(pow2(as_int(top2(ms)))))),
            Instr::AndNat => rep2(ms, MVal::MInt(band(as_int(top1(ms)), as_int(top2(ms))))),
            Instr::OrNat => rep2(ms, MVal::MInt(bor(as_int(top1(ms)), as_int(top2(ms))))),
            Instr::XorNat => rep2(ms, MVal::MInt(bxor(as_int(top1(ms)), as_int(top2(ms))))),
            Instr::NotInt => rep1(ms, MVal::MInt(-as_int(top1(ms)) - 1)),
        }
    }
}

#[logic]
pub fn wf(i: Instr, ms: Seq<MVal>) -> bool {
    pearlite! {
        match i {
            Instr::NotInt => ms.len() >= 1 && is_int(top1(ms)),
            _ => ms.len() >= 2 && is_int(top1(ms)) && is_int(top2(ms)),
        }
    }
}

/// **G2 per-instruction correctness.**
#[requires(wf(*instr, model_stack(self_@)))]
#[ensures(model_stack((^self_)@) == step(*instr, model_stack(self_@)))]
pub fn exec_one(self_: &mut Stack, instr: &Instr) {
    let old = snapshot!(self_@);
    match instr {
        Instr::Ediv => {
            let a = self_.pop();
            let b = self_.pop();
            match (&a, &b) {
                (TypedValue::Int(x), TypedValue::Int(y)) => match x.ediv(y) {
                    Some((q, r)) => self_.push(TypedValue::Some_(Box::new(TypedValue::Pair(
                        Box::new(TypedValue::Int(q)),
                        Box::new(TypedValue::Int(r)),
                    )))),
                    None => self_.push(TypedValue::None_),
                },
                _ => {}
            }
        }
        Instr::Lsl => {
            let a = self_.pop();
            let b = self_.pop();
            match (&a, &b) {
                (TypedValue::Int(x), TypedValue::Int(y)) => self_.push(TypedValue::Int(x.lsl(y))),
                _ => {}
            }
        }
        Instr::Lsr => {
            let a = self_.pop();
            let b = self_.pop();
            match (&a, &b) {
                (TypedValue::Int(x), TypedValue::Int(y)) => self_.push(TypedValue::Int(x.lsr(y))),
                _ => {}
            }
        }
        Instr::AndNat => {
            let a = self_.pop();
            let b = self_.pop();
            match (&a, &b) {
                (TypedValue::Int(x), TypedValue::Int(y)) => self_.push(TypedValue::Int(x.band(y))),
                _ => {}
            }
        }
        Instr::OrNat => {
            let a = self_.pop();
            let b = self_.pop();
            match (&a, &b) {
                (TypedValue::Int(x), TypedValue::Int(y)) => self_.push(TypedValue::Int(x.bor(y))),
                _ => {}
            }
        }
        Instr::XorNat => {
            let a = self_.pop();
            let b = self_.pop();
            match (&a, &b) {
                (TypedValue::Int(x), TypedValue::Int(y)) => self_.push(TypedValue::Int(x.bxor(y))),
                _ => {}
            }
        }
        Instr::NotInt => {
            let a = self_.pop();
            match &a {
                TypedValue::Int(x) => self_.push(TypedValue::Int(x.lnot())),
                _ => {}
            }
        }
    }
    proof_assert!(model_stack(self_@).ext_eq(step(*instr, model_stack(*old))));
}
