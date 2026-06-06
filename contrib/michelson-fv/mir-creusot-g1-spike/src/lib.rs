//! Grind batch **G1** — comparison / boolean / coercion completion.
//!
//! `NEQ`, `LE`, `GE` (compared-to-zero predicates), `XOR` (bool), `INT`
//! (`nat → int`, value identity), `ISNAT` (`int → option nat`). All reuse the
//! `Mint` `val: Int` boundary and the `Box`-recursive value model (option result
//! for `ISNAT`). Proven `exec_one ≡ step`.

use creusot_std::prelude::*;

pub struct Mint(i128);

#[trusted]
#[logic]
pub fn val(m: Mint) -> Int {
    pearlite! { m.0@ }
}

impl Mint {
    #[trusted]
    #[ensures(result == (val(*self) != 0))]
    pub fn nez(&self) -> bool {
        self.0 != 0
    }
    #[trusted]
    #[ensures(result == (val(*self) <= 0))]
    pub fn lez(&self) -> bool {
        self.0 <= 0
    }
    #[trusted]
    #[ensures(result == (val(*self) >= 0))]
    pub fn gez(&self) -> bool {
        self.0 >= 0
    }
    /// `ISNAT`: clone-through when non-negative (value identity).
    #[trusted]
    #[ensures(val(result) == val(*self))]
    pub fn copy(&self) -> Mint {
        Mint(self.0)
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
    Neq,
    Le,
    Ge,
    Xor,
    Int,
    IsNat,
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
pub fn is_bool(m: MVal) -> bool {
    pearlite! { match m { MVal::MBool(_) => true, _ => false } }
}
#[logic]
pub fn as_int(m: MVal) -> Int {
    pearlite! { match m { MVal::MInt(n) => n, _ => 0 } }
}
#[logic]
pub fn as_bool(m: MVal) -> bool {
    pearlite! { match m { MVal::MBool(b) => b, _ => false } }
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
            Instr::Neq => rep1(ms, MVal::MBool(as_int(top1(ms)) != 0)),
            Instr::Le => rep1(ms, MVal::MBool(as_int(top1(ms)) <= 0)),
            Instr::Ge => rep1(ms, MVal::MBool(as_int(top1(ms)) >= 0)),
            Instr::Xor => rep2(ms, MVal::MBool(as_bool(top1(ms)) != as_bool(top2(ms)))),
            Instr::Int => rep1(ms, MVal::MInt(as_int(top1(ms)))),
            Instr::IsNat => rep1(ms, if as_int(top1(ms)) >= 0 {
                MVal::MSome(Box::new(MVal::MInt(as_int(top1(ms)))))
            } else {
                MVal::MNone
            }),
        }
    }
}

#[logic]
pub fn wf(i: Instr, ms: Seq<MVal>) -> bool {
    pearlite! {
        match i {
            Instr::Neq | Instr::Le | Instr::Ge | Instr::Int | Instr::IsNat =>
                ms.len() >= 1 && is_int(top1(ms)),
            Instr::Xor => ms.len() >= 2 && is_bool(top1(ms)) && is_bool(top2(ms)),
        }
    }
}

/// **G1 per-instruction correctness.**
#[requires(wf(*instr, model_stack(self_@)))]
#[ensures(model_stack((^self_)@) == step(*instr, model_stack(self_@)))]
pub fn exec_one(self_: &mut Stack, instr: &Instr) {
    let old = snapshot!(self_@);
    match instr {
        Instr::Neq => {
            let a = self_.pop();
            match &a {
                TypedValue::Int(x) => self_.push(TypedValue::Bool(x.nez())),
                _ => {}
            }
        }
        Instr::Le => {
            let a = self_.pop();
            match &a {
                TypedValue::Int(x) => self_.push(TypedValue::Bool(x.lez())),
                _ => {}
            }
        }
        Instr::Ge => {
            let a = self_.pop();
            match &a {
                TypedValue::Int(x) => self_.push(TypedValue::Bool(x.gez())),
                _ => {}
            }
        }
        Instr::Xor => {
            let a = self_.pop();
            let b = self_.pop();
            match (&a, &b) {
                (TypedValue::Bool(x), TypedValue::Bool(y)) => self_.push(TypedValue::Bool(*x != *y)),
                _ => {}
            }
        }
        Instr::Int => {
            let a = self_.pop();
            match &a {
                TypedValue::Int(x) => self_.push(TypedValue::Int(x.copy())),
                _ => {}
            }
        }
        Instr::IsNat => {
            let a = self_.pop();
            match &a {
                TypedValue::Int(x) => {
                    if x.gez() {
                        self_.push(TypedValue::Some_(Box::new(TypedValue::Int(x.copy()))));
                    } else {
                        self_.push(TypedValue::None_);
                    }
                }
                _ => {}
            }
        }
    }
    proof_assert!(model_stack(self_@).ext_eq(step(*instr, model_stack(*old))));
}
