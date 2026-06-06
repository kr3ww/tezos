//! Grind batch **G15** — comb addressing: `GET n`, `UPDATE n`.
//!
//! Michelson `GET k`/`UPDATE k` index into a right-comb `(a,b,c,…) = Pair(a,
//! Pair(b, …))`. Representative exemplars on the `Box` value model (the G3 recipe):
//! `GET 3` (= car of cdr), `UPDATE 1` (replace the first field). Proven
//! `exec_one ≡ step`. The remaining indices are the same nested-pair navigation.

use creusot_std::prelude::*;

pub enum TypedValue {
    Int(i64),
    Pair(Box<TypedValue>, Box<TypedValue>),
}

pub enum MVal {
    MInt(Int),
    MPair(Box<MVal>, Box<MVal>),
}

#[logic]
pub fn model(v: TypedValue) -> MVal {
    pearlite! {
        match v {
            TypedValue::Int(n) => MVal::MInt(n@),
            TypedValue::Pair(l, r) => MVal::MPair(Box::new(model(*l)), Box::new(model(*r))),
        }
    }
}

#[logic]
pub fn model_stack(s: Seq<TypedValue>) -> Seq<MVal> {
    pearlite! { Seq::create(s.len(), |i: Int| model(s[i])) }
}

pub enum Instr {
    /// `GET 3` = car of cdr.
    Get3,
    /// `UPDATE 1` = replace the first field (car).
    Update1,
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
pub fn is_pair(m: MVal) -> bool {
    pearlite! { match m { MVal::MPair(_, _) => true, _ => false } }
}
#[logic]
pub fn car(m: MVal) -> MVal {
    pearlite! { match m { MVal::MPair(l, _) => *l, _ => MVal::MInt(0) } }
}
#[logic]
pub fn cdr(m: MVal) -> MVal {
    pearlite! { match m { MVal::MPair(_, r) => *r, _ => MVal::MInt(0) } }
}
#[logic]
pub fn top1(ms: Seq<MVal>) -> MVal {
    pearlite! { ms[ms.len() - 1] }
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
            // GET 3: car of cdr of the top comb
            Instr::Get3 => rep1(ms, car(cdr(top1(ms)))),
            // UPDATE 1: x : Pair(_, r) -> Pair(x, r)   (x is top, comb is second)
            Instr::Update1 => rep2(ms, MVal::MPair(
                Box::new(ms[ms.len() - 1]),
                Box::new(cdr(ms[ms.len() - 2])),
            )),
        }
    }
}

#[logic]
pub fn wf(i: Instr, ms: Seq<MVal>) -> bool {
    pearlite! {
        match i {
            Instr::Get3 => ms.len() >= 1 && is_pair(top1(ms)) && is_pair(cdr(top1(ms))),
            Instr::Update1 => ms.len() >= 2 && is_pair(ms[ms.len() - 2]),
        }
    }
}

/// **G15 per-instruction correctness.**
#[requires(wf(*instr, model_stack(self_@)))]
#[ensures(model_stack((^self_)@) == step(*instr, model_stack(self_@)))]
pub fn exec_one(self_: &mut Stack, instr: &Instr) {
    let old = snapshot!(self_@);
    match instr {
        Instr::Get3 => {
            let comb = self_.pop();
            match comb {
                TypedValue::Pair(_a, rest) => match *rest {
                    TypedValue::Pair(b, _cd) => self_.push(*b),
                    _ => {}
                },
                _ => {}
            }
        }
        Instr::Update1 => {
            let x = self_.pop();
            let comb = self_.pop();
            match comb {
                TypedValue::Pair(_a, rest) => {
                    self_.push(TypedValue::Pair(Box::new(x), rest));
                }
                _ => {}
            }
        }
    }
    proof_assert!(model_stack(self_@).ext_eq(step(*instr, model_stack(*old))));
}
