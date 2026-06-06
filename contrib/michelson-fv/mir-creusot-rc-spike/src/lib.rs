//! Creusot spike — the `Rc<Value>` axis.
//!
//! Tests the PDF's claim that Creusot models smart pointers directly: here the
//! stack is the *faithful* MIR shape `Vec<Rc<Value>>` (a `Value` enum behind an
//! `Rc`, immutable sharing), and we prove the ADD handler functionally correct
//! plus a concrete program — without rewriting the `Rc`/`Vec` representation.
//!
//! Creusot's `Rc<T>` model (from `creusot-std`): `*x@` is the pointee, `Rc::new`
//! ensures `*result@ == value`, deref/`as_ref` give `*result == *(*self)@`,
//! `clone == *self`. So `Rc` is observationally the inner value — exactly the
//! PDF's "branch 1 / immutable Rc".

use creusot_std::prelude::*;
use std::rc::Rc;

pub enum Value {
    Int(i64),
    Bool(bool),
}

// --- logic helpers on `Value` (used to state specs about the pointee) -------

#[logic]
pub fn is_int(v: Value) -> bool {
    pearlite! { match v { Value::Int(_) => true, _ => false } }
}

#[logic]
pub fn ival(v: Value) -> Int {
    pearlite! { match v { Value::Int(n) => n@, _ => 0 } }
}

// --- the stack, kept as the real `Vec<Rc<Value>>` --------------------------

pub struct Stack(Vec<Rc<Value>>);

impl View for Stack {
    type ViewTy = Seq<Rc<Value>>;
    #[logic]
    fn view(self) -> Seq<Rc<Value>> {
        pearlite! { self.0@ }
    }
}

impl Stack {
    #[ensures(result@ == self@.len())]
    pub fn len(&self) -> usize {
        self.0.len()
    }

    #[ensures((^self)@ == self@.push_back(v))]
    pub fn push(&mut self, v: Rc<Value>) {
        self.0.push(v);
    }

    #[requires(self@.len() > 0)]
    #[ensures(result == self@[self@.len() - 1])]
    #[ensures(self@ == (^self)@.push_back(result))]
    pub fn pop(&mut self) -> Rc<Value> {
        self.0.pop().unwrap()
    }

    /// ADD over `Rc<Value>`: the two top values must be `Int`, no overflow; the
    /// new top is `Int` of their sum. Specs talk about the *pointee* via `*..@`.
    #[requires(self@.len() >= 2)]
    #[requires(is_int(*self@[self@.len() - 1]@))]
    #[requires(is_int(*self@[self@.len() - 2]@))]
    #[requires(i64::MIN@ <= ival(*self@[self@.len() - 1]@) + ival(*self@[self@.len() - 2]@))]
    #[requires(ival(*self@[self@.len() - 1]@) + ival(*self@[self@.len() - 2]@) <= i64::MAX@)]
    #[ensures((^self)@.len() == self@.len() - 1)]
    #[ensures(is_int(*(^self)@[(^self)@.len() - 1]@))]
    #[ensures(ival(*(^self)@[(^self)@.len() - 1]@)
              == ival(*self@[self@.len() - 1]@) + ival(*self@[self@.len() - 2]@))]
    pub fn exec_add(&mut self) {
        let a = self.pop();
        let b = self.pop();
        let sum = match (&*a, &*b) {
            (Value::Int(x), Value::Int(y)) => *x + *y,
            // ruled out by the preconditions:
            _ => 0,
        };
        self.push(Rc::new(Value::Int(sum)));
    }
}

// --- concrete program: PUSH 4 ; PUSH 7 ; ADD ⇒ top is Int 11 ---------------

#[ensures(is_int(*result@))]
#[ensures(ival(*result@) == 11)]
pub fn demo_add() -> Rc<Value> {
    let mut s = Stack(Vec::new());
    s.push(Rc::new(Value::Int(4)));
    s.push(Rc::new(Value::Int(7)));
    s.exec_add();
    s.pop()
}
