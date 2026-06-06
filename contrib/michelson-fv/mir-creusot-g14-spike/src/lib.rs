//! Grind batch **G14** — `LOOP` (the loop control-flow shape).
//!
//! A fuel interpreter whose `LOOP body` re-enters until the boolean on top is false.
//! Proven `interp ≡ denote`. Creusot forbids *mutually* recursive logic functions,
//! so the loop is **inlined** into a single self-recursive `denote`: after running
//! the body once, the continuation is `denote(Op(Loop body, Halt), …)` — `denote`
//! calling itself on a rebuilt one-instruction loop. The executable `interp` mirrors
//! it (self-recursion on the body and on a rebuilt `Op(Loop body, Halt)`). The loop
//! counterpart to G5's branching — the last structurally-distinct control-flow shape.

use creusot_std::prelude::*;

pub enum Value {
    Int(i64),
    Bool(bool),
}

pub enum Instr {
    Push(Value),
    Loop(Box<Code>),
}

pub enum Code {
    Halt,
    Op(Instr, Box<Code>),
}

pub enum Error {
    OutOfFuel,
    TypeError,
}

/// The one-instruction loop program `{ LOOP body }` — used identically in `denote`,
/// `safe` and `interp_loop`'s contract, so no cross-form `Box` identity is needed.
#[logic]
pub fn loop_of(body: Code) -> Code {
    pearlite! { Code::Op(Instr::Loop(Box::new(body)), Box::new(Code::Halt)) }
}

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
                        Instr::Push(v) => stk.push_back(v),
                        // inline loop: inspect the top bool, run body, re-enter on
                        // `loop_of(body)` (self-recursion).
                        Instr::Loop(body) => {
                            if stk.len() >= 1 {
                                match stk[stk.len() - 1] {
                                    Value::Bool(b) => {
                                        let s = stk.subsequence(0, stk.len() - 1);
                                        if b {
                                            denote(fuel - 1, loop_of(*body),
                                                denote(fuel - 1, *body, s))
                                        } else { s }
                                    }
                                    _ => stk,
                                }
                            } else { stk }
                        }
                    };
                    denote(fuel - 1, *rest, stk1)
                }
            }
        }
    }
}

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
                        Instr::Push(v) => safe(fuel - 1, *rest, stk.push_back(v)),
                        Instr::Loop(body) => {
                            stk.len() >= 1
                            && match stk[stk.len() - 1] {
                                Value::Bool(b) => {
                                    let s = stk.subsequence(0, stk.len() - 1);
                                    if b {
                                        safe(fuel - 1, *body, s)
                                        && safe(fuel - 1, loop_of(*body), denote(fuel - 1, *body, s))
                                        && safe(fuel - 1, *rest,
                                            denote(fuel - 1, loop_of(*body), denote(fuel - 1, *body, s)))
                                    } else {
                                        safe(fuel - 1, *rest, s)
                                    }
                                }
                                _ => false,
                            }
                        }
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

#[trusted]
#[ensures(result == *v)]
fn clone_value(v: &Value) -> Value {
    match v {
        Value::Int(n) => Value::Int(*n),
        Value::Bool(b) => Value::Bool(*b),
    }
}

/// `interp ≡ denote` for every `safe` program.
#[requires(safe(fuel@, *code, stack@))]
#[ensures(match result {
    Ok(()) => (^stack)@ == denote(fuel@, *code, stack@),
    Err(_) => false,
})]
pub fn interp(fuel: usize, code: &Code, stack: &mut Stack) -> Result<(), Error> {
    if fuel == 0 {
        return Err(Error::OutOfFuel);
    }
    let old = snapshot!(stack@);
    let (instr, rest) = match code {
        Code::Halt => return Ok(()),
        Code::Op(instr, rest) => (instr, rest),
    };
    match instr {
        Instr::Push(v) => {
            stack.push(clone_value(v));
            proof_assert!(denote(fuel@, *code, *old) == denote(fuel@ - 1, **rest, stack@));
            proof_assert!(safe(fuel@ - 1, **rest, stack@));
        }
        Instr::Loop(body) => {
            proof_assert!(safe(fuel@, loop_of(**body), stack@));
            match interp_loop(fuel, body, stack) {
                Ok(()) => (),
                Err(e) => return Err(e),
            }
            proof_assert!(denote(fuel@, *code, *old) == denote(fuel@ - 1, **rest, stack@));
            proof_assert!(safe(fuel@ - 1, **rest, stack@));
        }
    }
    interp(fuel - 1, rest, stack)
}

/// Runs `{ LOOP body }` to completion: `interp_loop ≡ denote(loop_of(body))`.
/// Mutually recursive with `interp` (executable mutual recursion is allowed; only
/// *logic* functions may not be mutually recursive).
#[requires(safe(fuel@, loop_of(*body), stack@))]
#[ensures(match result {
    Ok(()) => (^stack)@ == denote(fuel@, loop_of(*body), stack@),
    Err(_) => false,
})]
pub fn interp_loop(fuel: usize, body: &Code, stack: &mut Stack) -> Result<(), Error> {
    if fuel == 0 {
        return Err(Error::OutOfFuel);
    }
    let old = snapshot!(stack@);
    let top = stack.pop();
    proof_assert!(top == (*old)[(*old).len() - 1]);
    proof_assert!(stack@.ext_eq((*old).subsequence(0, (*old).len() - 1)));
    match top {
        Value::Bool(b) => {
            if b {
                match interp(fuel - 1, body, stack) {
                    Ok(()) => (),
                    Err(e) => return Err(e),
                }
                proof_assert!(safe(fuel@ - 1, loop_of(*body), stack@));
                proof_assert!(denote(fuel@, loop_of(*body), *old)
                    == denote(fuel@ - 1, loop_of(*body), stack@));
                interp_loop(fuel - 1, body, stack)
            } else {
                proof_assert!(denote(fuel@, loop_of(*body), *old) == stack@);
                Ok(())
            }
        }
        _ => Err(Error::TypeError),
    }
}
