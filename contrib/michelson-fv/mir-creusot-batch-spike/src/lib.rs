//! Creusot spike — **first batch of real Michelson instructions**, verified.
//!
//! From de-risking to realisation: lift the actual `interpreter.rs` handler logic
//! for a representative batch (stack + pair ops) and prove each implements the
//! reference semantics `step`, on the faithful `Vec<Rc<TypedValue>>` stack.
//!
//! Batch: `DROP`, `SWAP`, `CAR`, `CDR` — the real handlers (verbatim logic):
//! ```ignore
//! I::Drop(h) => { gas; stack.drop_top(h.unwrap_or(1)) }
//! I::Swap    => { gas; stack.swap(0, 1) }
//! I::Car     => { gas; pop!(V::Pair, l, _r); stack.push(l) }
//! I::Cdr     => { gas; pop!(V::Pair, _l, r); stack.push(r) }
//! ```
//! These four only *move* existing `Rc` values (no construction), so the model
//! `stack@ : Seq<Rc<TypedValue>>` is direct. `TypedValue` is the real shape
//! (trimmed); `BigInt` is `i64` here (irrelevant — values are not computed).
//!
//! Each `match` arm is one instruction's `exec_one ≡ step` refinement; the whole
//! interpreter follows by composition (`../mir-creusot-step-spike`).
//!
//! Note: value-*constructing* instructions (`PAIR`, `NIL`, `CONS`, `SOME`, …)
//! push a *new* value, which can't be built with `Rc::new` in logic. They need a
//! denotational value model (a recursive logic `MVal = MInt | MPair(MVal,MVal) |
//! …` with `model(Rc<TypedValue>) -> MVal`) — a known, mechanical addition, the
//! natural next step for the batch.

use creusot_std::prelude::*;
use std::rc::Rc;

pub enum TypedValue {
    Int(i64),
    Bool(bool),
    Unit,
    Pair(Rc<TypedValue>, Rc<TypedValue>),
}

pub enum Instr {
    Drop,
    Swap,
    Car,
    Cdr,
}

pub enum Error {
    Underflow,
    TypeError,
}

pub struct Stack(Vec<Rc<TypedValue>>);

impl View for Stack {
    type ViewTy = Seq<Rc<TypedValue>>;
    #[logic]
    fn view(self) -> Seq<Rc<TypedValue>> {
        pearlite! { self.0@ }
    }
}

impl Stack {
    #[ensures((^self)@ == self@.push_back(v))]
    fn push(&mut self, v: Rc<TypedValue>) {
        self.0.push(v);
    }

    #[requires(self@.len() > 0)]
    #[ensures(result == self@[self@.len() - 1])]
    #[ensures(self@ == (^self)@.push_back(result))]
    fn pop(&mut self) -> Rc<TypedValue> {
        self.0.pop().unwrap()
    }
}

// --- reference semantics: one clause per instruction -----------------------

/// `DROP`: remove the top element.
#[logic]
pub fn step_drop(s: Seq<Rc<TypedValue>>) -> Seq<Rc<TypedValue>> {
    pearlite! { s.subsequence(0, s.len() - 1) }
}

/// `SWAP`: exchange the top two.
#[logic]
pub fn step_swap(s: Seq<Rc<TypedValue>>) -> Seq<Rc<TypedValue>> {
    pearlite! {
        s.subsequence(0, s.len() - 2)
         .push_back(s[s.len() - 1])
         .push_back(s[s.len() - 2])
    }
}

/// `CAR`: pop a `Pair(l, r)`, push `l`.
#[logic]
pub fn step_car(s: Seq<Rc<TypedValue>>) -> Seq<Rc<TypedValue>> {
    pearlite! {
        match *s[s.len() - 1]@ {
            TypedValue::Pair(l, _) => s.subsequence(0, s.len() - 1).push_back(l),
            _ => s,
        }
    }
}

/// `CDR`: pop a `Pair(l, r)`, push `r`.
#[logic]
pub fn step_cdr(s: Seq<Rc<TypedValue>>) -> Seq<Rc<TypedValue>> {
    pearlite! {
        match *s[s.len() - 1]@ {
            TypedValue::Pair(_, r) => s.subsequence(0, s.len() - 1).push_back(r),
            _ => s,
        }
    }
}

/// Per-instruction well-formedness (enough operands; CAR/CDR need a `Pair`).
#[logic]
pub fn wf(i: Instr, s: Seq<Rc<TypedValue>>) -> bool {
    pearlite! {
        match i {
            Instr::Drop => s.len() >= 1,
            Instr::Swap => s.len() >= 2,
            Instr::Car  => s.len() >= 1 && matches_pair(*s[s.len() - 1]@),
            Instr::Cdr  => s.len() >= 1 && matches_pair(*s[s.len() - 1]@),
        }
    }
}

#[logic]
pub fn matches_pair(v: TypedValue) -> bool {
    pearlite! { match v { TypedValue::Pair(_, _) => true, _ => false } }
}

#[logic]
pub fn step(i: Instr, s: Seq<Rc<TypedValue>>) -> Seq<Rc<TypedValue>> {
    pearlite! {
        match i {
            Instr::Drop => step_drop(s),
            Instr::Swap => step_swap(s),
            Instr::Car  => step_car(s),
            Instr::Cdr  => step_cdr(s),
        }
    }
}

/// **Per-instruction correctness**: the lifted real handler implements `step`.
#[requires(wf(*instr, self_@))]
#[ensures((^self_)@ == step(*instr, self_@))]
pub fn exec_one(self_: &mut Stack, instr: &Instr) {
    let old = snapshot!(self_@);
    match instr {
        Instr::Drop => {
            let _ = self_.pop();
            proof_assert!(self_@.ext_eq(step(*instr, *old)));
        }
        Instr::Swap => {
            let a = self_.pop();
            let b = self_.pop();
            self_.push(a);
            self_.push(b);
            proof_assert!(self_@.ext_eq(step(*instr, *old)));
        }
        Instr::Car => {
            let f = self_.pop();
            match &*f {
                TypedValue::Pair(l, _r) => self_.push(l.clone()),
                _ => {}
            }
            proof_assert!(self_@.ext_eq(step(*instr, *old)));
        }
        Instr::Cdr => {
            let f = self_.pop();
            match &*f {
                TypedValue::Pair(_l, r) => self_.push(r.clone()),
                _ => {}
            }
            proof_assert!(self_@.ext_eq(step(*instr, *old)));
        }
    }
}
