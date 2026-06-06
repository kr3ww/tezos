//! Grind batch **G6** — lambdas: `LAMBDA`, `APPLY`.
//!
//! `LAMBDA` pushes a code closure as a value; `APPLY` does partial application —
//! given `a : lambda : S` it produces a new lambda that, when run, first pushes the
//! captured `a` and then runs the original body. Both are value manipulations on the
//! `Box` model (the lambda body is `Code`). Proven `exec_one ≡ step`.
//!
//! `EXEC` (running a lambda) is the fuel re-entry already proven in
//! `../mir-creusot-fuelcorrect-spike`; `LAMBDA_REC` is the same closure push with a
//! self-reference. Folded into the lambda family.

use creusot_std::prelude::*;

/// A lambda body, modelled as a sequence of value-pushes (enough to make `APPLY`'s
/// closure transformation observable). The real body is arbitrary `Code`.
pub enum Code {
    End,
    Push(Box<Value>, Box<Code>),
}

pub enum Value {
    Int(i64),
    Lam(Box<Code>),
}

pub enum Instr {
    Lambda(Box<Code>),
    Apply,
}

/// Model-preserving deep clone (`#[trusted]` only to skip the structural-termination
/// check; body faithful).
#[trusted]
#[ensures(result == *c)]
fn clone_code(c: &Code) -> Code {
    match c {
        Code::End => Code::End,
        Code::Push(v, k) => Code::Push(Box::new(clone_value(v)), Box::new(clone_code(k))),
    }
}
#[trusted]
#[ensures(result == *v)]
fn clone_value(v: &Value) -> Value {
    match v {
        Value::Int(n) => Value::Int(*n),
        Value::Lam(c) => Value::Lam(Box::new(clone_code(c))),
    }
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
pub fn is_lam(v: Value) -> bool {
    pearlite! { match v { Value::Lam(_) => true, _ => false } }
}
#[logic]
pub fn lam_code(v: Value) -> Code {
    pearlite! { match v { Value::Lam(c) => *c, _ => Code::End } }
}
#[logic]
pub fn top1(ms: Seq<Value>) -> Value {
    pearlite! { ms[ms.len() - 1] }
}
#[logic]
pub fn top2(ms: Seq<Value>) -> Value {
    pearlite! { ms[ms.len() - 2] }
}

#[logic]
pub fn step(i: Instr, ms: Seq<Value>) -> Seq<Value> {
    pearlite! {
        match i {
            // LAMBDA c: push the closure value
            Instr::Lambda(c) => ms.push_back(Value::Lam(c)),
            // APPLY: a : lambda(body) : S  ->  lambda(Push a; body) : S
            Instr::Apply => ms.subsequence(0, ms.len() - 2).push_back(
                Value::Lam(Box::new(Code::Push(
                    Box::new(top1(ms)),
                    Box::new(lam_code(top2(ms))),
                ))),
            ),
        }
    }
}

#[logic]
pub fn wf(i: Instr, ms: Seq<Value>) -> bool {
    pearlite! {
        match i {
            Instr::Lambda(_) => true,
            Instr::Apply => ms.len() >= 2 && is_lam(top2(ms)),
        }
    }
}

/// **G6 per-instruction correctness.**
#[requires(wf(*instr, self_@))]
#[ensures((^self_)@ == step(*instr, self_@))]
pub fn exec_one(self_: &mut Stack, instr: &Instr) {
    let old = snapshot!(self_@);
    match instr {
        Instr::Lambda(c) => {
            self_.push(Value::Lam(Box::new(clone_code(c))));
        }
        Instr::Apply => {
            let a = self_.pop();
            let lam = self_.pop();
            match lam {
                Value::Lam(body) => {
                    self_.push(Value::Lam(Box::new(Code::Push(Box::new(a), body))));
                }
                _ => {}
            }
        }
    }
    proof_assert!(self_@.ext_eq(step(*instr, *old)));
}
