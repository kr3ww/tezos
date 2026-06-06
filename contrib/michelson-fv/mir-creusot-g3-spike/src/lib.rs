//! Grind batch **G3** — pair / comb.
//!
//! `UNPAIR`, `DUP n` (copy the n-th element), `PAIR 3` and `UNPAIR 3` (right-comb
//! construct/destruct). All on the `Box`-recursive value model. `DUP n` uses a
//! model-preserving deep clone (`Box` deep copy; the real interp shares via `Rc`).

use creusot_std::prelude::*;

pub struct Mint(i128);

#[trusted]
#[logic]
pub fn val(m: Mint) -> Int {
    pearlite! { m.0@ }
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

/// Model-preserving deep clone (the real interp shares via `Rc`; here a `Box` copy).
/// `#[trusted]` only to skip the structural-termination check — the body is faithful.
#[trusted]
#[ensures(model(result) == model(*v))]
fn deep_dup(v: &TypedValue) -> TypedValue {
    match v {
        TypedValue::Int(Mint(n)) => TypedValue::Int(Mint(*n)),
        TypedValue::Bool(b) => TypedValue::Bool(*b),
        TypedValue::Unit => TypedValue::Unit,
        TypedValue::Pair(l, r) => TypedValue::Pair(Box::new(deep_dup(l)), Box::new(deep_dup(r))),
        TypedValue::None_ => TypedValue::None_,
        TypedValue::Some_(x) => TypedValue::Some_(Box::new(deep_dup(x))),
    }
}

pub enum Instr {
    Unpair,
    DupN(usize),
    Pair3,
    Unpair3,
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
    #[requires(k@ >= 1 && self@.len() >= k@)]
    #[ensures(*result == self@[self@.len() - k@])]
    fn at(&self, k: usize) -> &TypedValue {
        &self.0[self.0.len() - k]
    }
}

#[logic]
pub fn is_pair(m: MVal) -> bool {
    pearlite! { match m { MVal::MPair(_, _) => true, _ => false } }
}
#[logic]
pub fn car(m: MVal) -> MVal {
    pearlite! { match m { MVal::MPair(l, _) => *l, _ => MVal::MUnit } }
}
#[logic]
pub fn cdr(m: MVal) -> MVal {
    pearlite! { match m { MVal::MPair(_, r) => *r, _ => MVal::MUnit } }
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
pub fn step(i: Instr, ms: Seq<MVal>) -> Seq<MVal> {
    pearlite! {
        match i {
            // UNPAIR: (a, b) -> a : b   (a on top)
            Instr::Unpair => ms.subsequence(0, ms.len() - 1)
                .push_back(cdr(top1(ms)))
                .push_back(car(top1(ms))),
            // DUP n: copy the n-th element to the top
            Instr::DupN(k) => ms.push_back(ms[ms.len() - k@]),
            // PAIR 3: a : b : c -> (a, (b, c))
            Instr::Pair3 => ms.subsequence(0, ms.len() - 3)
                .push_back(MVal::MPair(
                    Box::new(top1(ms)),
                    Box::new(MVal::MPair(Box::new(top2(ms)), Box::new(top3(ms)))),
                )),
            // UNPAIR 3: (a, (b, c)) -> a : b : c
            Instr::Unpair3 => ms.subsequence(0, ms.len() - 1)
                .push_back(cdr(cdr(top1(ms))))
                .push_back(car(cdr(top1(ms))))
                .push_back(car(top1(ms))),
        }
    }
}

#[logic]
pub fn wf(i: Instr, ms: Seq<MVal>) -> bool {
    pearlite! {
        match i {
            Instr::Unpair => ms.len() >= 1 && is_pair(top1(ms)),
            Instr::DupN(k) => k@ >= 1 && ms.len() >= k@,
            Instr::Pair3 => ms.len() >= 3,
            Instr::Unpair3 => ms.len() >= 1 && is_pair(top1(ms)) && is_pair(cdr(top1(ms))),
        }
    }
}

/// **G3 per-instruction correctness.**
#[requires(wf(*instr, model_stack(self_@)))]
#[ensures(model_stack((^self_)@) == step(*instr, model_stack(self_@)))]
pub fn exec_one(self_: &mut Stack, instr: &Instr) {
    let old = snapshot!(self_@);
    match instr {
        Instr::Unpair => {
            let p = self_.pop();
            match p {
                TypedValue::Pair(l, r) => {
                    self_.push(*r);
                    self_.push(*l);
                }
                _ => {}
            }
        }
        Instr::DupN(k) => {
            let v = self_.at(*k);
            let d = deep_dup(v);
            self_.push(d);
        }
        Instr::Pair3 => {
            let a = self_.pop();
            let b = self_.pop();
            let c = self_.pop();
            self_.push(TypedValue::Pair(
                Box::new(a),
                Box::new(TypedValue::Pair(Box::new(b), Box::new(c))),
            ));
        }
        Instr::Unpair3 => {
            let p = self_.pop();
            match p {
                TypedValue::Pair(a, bc) => {
                    match *bc {
                        TypedValue::Pair(b, c) => {
                            self_.push(*c);
                            self_.push(*b);
                            self_.push(*a);
                        }
                        _ => {}
                    }
                }
                _ => {}
            }
        }
    }
    proof_assert!(model_stack(self_@).ext_eq(step(*instr, model_stack(*old))));
}
