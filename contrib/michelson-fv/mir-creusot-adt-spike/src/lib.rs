//! Creusot spike — **option / union / list construction** (`SOME`/`NONE`/`LEFT`/
//! `RIGHT`/`NIL`/`CONS`).
//!
//! Breadth batch over the full algebraic value family, all value-*constructing*,
//! all landing in the `Box`-recursive value model (the recipe proven on `PAIR`).
//! Lists are a `Box` cons-list (`Nil`/`Cons(head, tail)`), so `CONS` exercises a
//! *recursive* constructor. Proven `exec_one ≡ step` for the 6 instructions.

use creusot_std::prelude::*;

pub enum TypedValue {
    Int(i64),
    Bool(bool),
    Unit,
    Pair(Box<TypedValue>, Box<TypedValue>),
    None_,
    Some_(Box<TypedValue>),
    Left(Box<TypedValue>),
    Right(Box<TypedValue>),
    Nil,
    Cons(Box<TypedValue>, Box<TypedValue>),
}

/// Logic mirror, recursive through `Box` (structurally decreasing — no `#[variant]`).
pub enum MVal {
    MInt(Int),
    MBool(bool),
    MUnit,
    MPair(Box<MVal>, Box<MVal>),
    MNone,
    MSome(Box<MVal>),
    MLeft(Box<MVal>),
    MRight(Box<MVal>),
    MNil,
    MCons(Box<MVal>, Box<MVal>),
}

#[logic]
pub fn model(v: TypedValue) -> MVal {
    pearlite! {
        match v {
            TypedValue::Int(n) => MVal::MInt(n@),
            TypedValue::Bool(b) => MVal::MBool(b),
            TypedValue::Unit => MVal::MUnit,
            TypedValue::Pair(l, r) => MVal::MPair(Box::new(model(*l)), Box::new(model(*r))),
            TypedValue::None_ => MVal::MNone,
            TypedValue::Some_(x) => MVal::MSome(Box::new(model(*x))),
            TypedValue::Left(x) => MVal::MLeft(Box::new(model(*x))),
            TypedValue::Right(x) => MVal::MRight(Box::new(model(*x))),
            TypedValue::Nil => MVal::MNil,
            TypedValue::Cons(h, t) => MVal::MCons(Box::new(model(*h)), Box::new(model(*t))),
        }
    }
}

#[logic]
pub fn model_stack(s: Seq<TypedValue>) -> Seq<MVal> {
    pearlite! { Seq::create(s.len(), |i: Int| model(s[i])) }
}

pub enum Instr {
    None_,
    Some_,
    Left,
    Right,
    Nil,
    Cons,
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
pub fn top1(ms: Seq<MVal>) -> MVal {
    pearlite! { ms[ms.len() - 1] }
}
#[logic]
pub fn top2(ms: Seq<MVal>) -> MVal {
    pearlite! { ms[ms.len() - 2] }
}
#[logic]
pub fn pop1(ms: Seq<MVal>) -> Seq<MVal> {
    pearlite! { ms.subsequence(0, ms.len() - 1) }
}
#[logic]
pub fn pop2(ms: Seq<MVal>) -> Seq<MVal> {
    pearlite! { ms.subsequence(0, ms.len() - 2) }
}

#[logic]
pub fn step(i: Instr, ms: Seq<MVal>) -> Seq<MVal> {
    pearlite! {
        match i {
            // NONE: push a None
            Instr::None_ => ms.push_back(MVal::MNone),
            // SOME: x -> Some x
            Instr::Some_ => pop1(ms).push_back(MVal::MSome(Box::new(top1(ms)))),
            // LEFT: x -> Left x
            Instr::Left => pop1(ms).push_back(MVal::MLeft(Box::new(top1(ms)))),
            // RIGHT: x -> Right x
            Instr::Right => pop1(ms).push_back(MVal::MRight(Box::new(top1(ms)))),
            // NIL: push an empty list
            Instr::Nil => ms.push_back(MVal::MNil),
            // CONS: head : tail -> (head :: tail)
            Instr::Cons => pop2(ms).push_back(MVal::MCons(Box::new(top1(ms)), Box::new(top2(ms)))),
        }
    }
}

#[logic]
pub fn is_list(m: MVal) -> bool {
    pearlite! { match m { MVal::MNil => true, MVal::MCons(_, _) => true, _ => false } }
}

#[logic]
pub fn wf(i: Instr, ms: Seq<MVal>) -> bool {
    pearlite! {
        match i {
            Instr::None_ | Instr::Nil => true,
            Instr::Some_ | Instr::Left | Instr::Right => ms.len() >= 1,
            // CONS requires a list on top of the element being prepended
            Instr::Cons => ms.len() >= 2 && is_list(top2(ms)),
        }
    }
}

/// **Per-instruction correctness** for the algebraic-construction batch.
#[requires(wf(*instr, model_stack(self_@)))]
#[ensures(model_stack((^self_)@) == step(*instr, model_stack(self_@)))]
pub fn exec_one(self_: &mut Stack, instr: &Instr) {
    let old = snapshot!(self_@);
    match instr {
        Instr::None_ => self_.push(TypedValue::None_),
        Instr::Some_ => {
            let x = self_.pop();
            self_.push(TypedValue::Some_(Box::new(x)));
        }
        Instr::Left => {
            let x = self_.pop();
            self_.push(TypedValue::Left(Box::new(x)));
        }
        Instr::Right => {
            let x = self_.pop();
            self_.push(TypedValue::Right(Box::new(x)));
        }
        Instr::Nil => self_.push(TypedValue::Nil),
        Instr::Cons => {
            let h = self_.pop();
            let t = self_.pop();
            self_.push(TypedValue::Cons(Box::new(h), Box::new(t)));
        }
    }
    proof_assert!(model_stack(self_@).ext_eq(step(*instr, model_stack(*old))));
}
