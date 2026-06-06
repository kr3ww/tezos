//! Creusot spike — **value-constructing instructions** (`PAIR`/`CAR`/`CDR`).
//!
//! Value-constructing handlers push a *new* value. With `TypedValue::Pair(Rc<..>,
//! Rc<..>)`, the constructed value can't be built in logic (`Rc::new` is a program
//! function). The clean model: represent the recursive value with **`Box`** rather
//! than `Rc` — sound for immutable Michelson values (`Rc<T> ≡ Box<T>` for
//! immutable sharing, the PDF's "branch 1"), and `Box::new` *is* allowed in logic.
//! Then the stack models as `Seq<TypedValue>` directly (no separate value model),
//! and `step_pair` builds `Pair(Box::new(..), ..)` in logic.
//!
//! Batch: `PAIR` (construct), `CAR`/`CDR` (destruct) — proven `exec_one ≡ step`.
//! (`Rc` is a perf optimisation for cheap `DUP`; the verification model uses
//! `Box`, exactly the identity-erasure the Coq route also required.)

use creusot_std::prelude::*;

pub enum TypedValue {
    Int(i64),
    Bool(bool),
    Unit,
    Pair(Box<TypedValue>, Box<TypedValue>),
}

pub enum Instr {
    Pair,
    Car,
    Cdr,
}

pub enum Error {
    Underflow,
    TypeError,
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

// --- reference semantics (the stack models as `Seq<TypedValue>` directly) ---

/// `PAIR`: pop `l` (top), `r` (below), push `Pair(l, r)`.
#[logic]
pub fn step_pair(s: Seq<TypedValue>) -> Seq<TypedValue> {
    pearlite! {
        s.subsequence(0, s.len() - 2)
         .push_back(TypedValue::Pair(
             Box::new(s[s.len() - 1]),
             Box::new(s[s.len() - 2]),
         ))
    }
}

/// `CAR`: pop `Pair(l, r)`, push `l`.
#[logic]
pub fn step_car(s: Seq<TypedValue>) -> Seq<TypedValue> {
    pearlite! {
        match s[s.len() - 1] {
            TypedValue::Pair(l, _) => s.subsequence(0, s.len() - 1).push_back(*l),
            _ => s,
        }
    }
}

/// `CDR`: pop `Pair(l, r)`, push `r`.
#[logic]
pub fn step_cdr(s: Seq<TypedValue>) -> Seq<TypedValue> {
    pearlite! {
        match s[s.len() - 1] {
            TypedValue::Pair(_, r) => s.subsequence(0, s.len() - 1).push_back(*r),
            _ => s,
        }
    }
}

#[logic]
pub fn is_pair(v: TypedValue) -> bool {
    pearlite! { match v { TypedValue::Pair(_, _) => true, _ => false } }
}

#[logic]
pub fn wf(i: Instr, s: Seq<TypedValue>) -> bool {
    pearlite! {
        match i {
            Instr::Pair => s.len() >= 2,
            Instr::Car  => s.len() >= 1 && is_pair(s[s.len() - 1]),
            Instr::Cdr  => s.len() >= 1 && is_pair(s[s.len() - 1]),
        }
    }
}

#[logic]
pub fn step(i: Instr, s: Seq<TypedValue>) -> Seq<TypedValue> {
    pearlite! {
        match i {
            Instr::Pair => step_pair(s),
            Instr::Car  => step_car(s),
            Instr::Cdr  => step_cdr(s),
        }
    }
}

/// **Per-instruction correctness**, including a value-*constructing* instruction.
#[requires(wf(*instr, self_@))]
#[ensures((^self_)@ == step(*instr, self_@))]
pub fn exec_one(self_: &mut Stack, instr: &Instr) {
    let old = snapshot!(self_@);
    match instr {
        Instr::Pair => {
            let l = self_.pop();
            let r = self_.pop();
            self_.push(TypedValue::Pair(Box::new(l), Box::new(r)));
            proof_assert!(self_@.ext_eq(step(*instr, *old)));
        }
        Instr::Car => {
            let f = self_.pop();
            match f {
                TypedValue::Pair(l, _r) => self_.push(*l),
                _ => {}
            }
            proof_assert!(self_@.ext_eq(step(*instr, *old)));
        }
        Instr::Cdr => {
            let f = self_.pop();
            match f {
                TypedValue::Pair(_l, r) => self_.push(*r),
                _ => {}
            }
            proof_assert!(self_@.ext_eq(step(*instr, *old)));
        }
    }
}
