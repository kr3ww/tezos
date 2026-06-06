//! Creusot spike — **functional correctness of a fuel-recursive interpreter**.
//!
//! The hardest (research-grade) item: not just *termination* of a fuel-recursive
//! interpreter, but proving it **computes the right result** (`interp ≡ denote`)
//! when the recursion is non-structural — `EXEC` re-enters `interp` on a lambda
//! body popped from the stack.
//!
//! Minimal instruction set (Push / PushLam / Exec) — no arithmetic, so the value
//! model stays structural; the stack is `Vec<Value>` whose model is `stack@ :
//! Seq<Value>` directly (no model bridge). The proof is by the recursion: each
//! recursive `interp` call's `#[ensures]` is the induction hypothesis, matched
//! against the corresponding `denote` unfolding.

use creusot_std::prelude::*;
use std::rc::Rc;

pub enum Value {
    Int(i64),
    Lam(Rc<Code>),
}

pub enum Instr {
    Push(i64),
    PushLam(Rc<Code>),
    Exec,
}

pub enum Code {
    Halt,
    Op(Instr, Rc<Code>),
}

pub enum Error {
    OutOfFuel,
    Underflow,
    TypeError,
}

/// Reference semantics: fold `code` over a model stack, fuel-bounded. Returns the
/// resulting stack; on any failure (out of fuel, underflow, type error) it just
/// stops — those cases are excluded by `safe`, so they never bind on the Ok path.
#[logic]
#[variant(fuel)]
pub fn denote(fuel: Int, code: Code, stk: Seq<Value>) -> Seq<Value> {
    pearlite! {
        if fuel <= 0 { stk }
        else {
            match code {
                Code::Halt => stk,
                Code::Op(instr, rest) => {
                    let stk1 = match instr {
                        Instr::Push(n) => stk.push_back(Value::Int(n)),
                        Instr::PushLam(b) => stk.push_back(Value::Lam(b)),
                        Instr::Exec => {
                            if stk.len() >= 1 {
                                match stk[stk.len() - 1] {
                                    Value::Lam(b) =>
                                        denote(fuel - 1, *b@, stk.subsequence(0, stk.len() - 1)),
                                    _ => stk,
                                }
                            } else { stk }
                        }
                    };
                    denote(fuel - 1, *rest@, stk1)
                }
            }
        }
    }
}

/// Well-formedness: enough fuel and every `Exec` has a lambda on top, all the way
/// down. Logic-only side condition for `interp`'s correctness.
#[logic]
#[variant(fuel)]
pub fn safe(fuel: Int, code: Code, stk: Seq<Value>) -> bool {
    pearlite! {
        if fuel <= 0 { false }
        else {
            match code {
                Code::Halt => true,
                Code::Op(instr, rest) => {
                    match instr {
                        Instr::Push(n) =>
                            safe(fuel - 1, *rest@, stk.push_back(Value::Int(n))),
                        Instr::PushLam(b) =>
                            safe(fuel - 1, *rest@, stk.push_back(Value::Lam(b))),
                        Instr::Exec =>
                            stk.len() >= 1
                            && match stk[stk.len() - 1] {
                                Value::Lam(b) =>
                                    safe(fuel - 1, *b@, stk.subsequence(0, stk.len() - 1))
                                    && safe(fuel - 1, *rest@,
                                            denote(fuel - 1, *b@, stk.subsequence(0, stk.len() - 1))),
                                _ => false,
                            },
                    }
                }
            }
        }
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

/// The executable interpreter, proven `interp ≡ denote` for every `safe` program.
#[requires(safe(fuel@, *code, stack@))]
#[ensures(match result {
    Ok(()) => (^stack)@ == denote(fuel@, *code, stack@),
    Err(_) => false,
})]
pub fn interp(fuel: usize, code: &Code, stack: &mut Stack) -> Result<(), Error> {
    let old = snapshot!(stack@);
    let (instr, rest) = match code {
        Code::Halt => return Ok(()),
        Code::Op(instr, rest) => (instr, rest),
    };
    match instr {
        Instr::Push(n) => {
            stack.push(Value::Int(*n));
        }
        Instr::PushLam(body) => {
            stack.push(Value::Lam(body.clone()));
        }
        Instr::Exec => {
            let f = stack.pop();
            // after popping the lambda, the stack is the entry stack minus its top
            proof_assert!(stack@.ext_eq((*old).subsequence(0, (*old).len() - 1)));
            proof_assert!(f == (*old)[(*old).len() - 1]);
            match f {
                Value::Lam(body) => match interp(fuel - 1, &body, stack) {
                    Ok(()) => (),
                    Err(e) => return Err(e),
                },
                _ => return Err(Error::TypeError),
            }
        }
    }
    // Unfold `denote`/`safe` one step on `code = Op(instr, rest)`: the whole-code
    // denotation from the entry stack equals the tail denotation from the current
    // (post-instruction) stack, and the tail is `safe` — so the recursive call's
    // precondition holds and its result discharges the postcondition.
    proof_assert!(denote(fuel@, *code, *old) == denote(fuel@ - 1, *rest@, stack@));
    proof_assert!(safe(fuel@ - 1, *rest@, stack@));
    interp(fuel - 1, rest, stack)
}
