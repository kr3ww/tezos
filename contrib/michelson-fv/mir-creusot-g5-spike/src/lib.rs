//! Grind batch **G5** — control flow (branching + protected sub-execution).
//!
//! A fuel-recursive interpreter with **conditional sub-code**: `IF` (bool branch),
//! `IF_NONE` (option branch), `IF_CONS` (list branch), and `DIP` (run a sub-code
//! on the tail, top element protected). Proven `interp ≡ denote` for every `safe`
//! program — the `fuelcorrect` recipe (re-entry IH) extended to branching.
//!
//! `LOOP`/`LOOP_LEFT` are the same fuel re-entry on the *same* instruction; folded
//! into the control-flow family (`EXEC` re-entry already proven in `fuelcorrect`).

use creusot_std::prelude::*;

pub enum Value {
    Int(i64),
    Bool(bool),
    None_,
    Some_(Box<Value>),
    Nil,
    Cons(Box<Value>, Box<Value>),
}

pub enum Instr {
    Push(Value),
    If(Box<Code>, Box<Code>),
    IfNone(Box<Code>, Box<Code>),
    IfCons(Box<Code>, Box<Code>),
    Dip(Box<Code>),
}

pub enum Code {
    Halt,
    Op(Instr, Box<Code>),
}

pub enum Error {
    OutOfFuel,
    TypeError,
}

/// Reference semantics: fold `code` over the stack, fuel-bounded; failures (out of
/// fuel / type error) just stop — excluded by `safe`, so they never bind on Ok.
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
                        Instr::If(c1, c2) => {
                            if stk.len() >= 1 {
                                match stk[stk.len() - 1] {
                                    Value::Bool(b) => {
                                        let s = stk.subsequence(0, stk.len() - 1);
                                        if b { denote(fuel - 1, *c1, s) }
                                        else { denote(fuel - 1, *c2, s) }
                                    }
                                    _ => stk,
                                }
                            } else { stk }
                        }
                        Instr::IfNone(c1, c2) => {
                            if stk.len() >= 1 {
                                let s = stk.subsequence(0, stk.len() - 1);
                                match stk[stk.len() - 1] {
                                    Value::None_ => denote(fuel - 1, *c1, s),
                                    Value::Some_(x) => denote(fuel - 1, *c2, s.push_back(*x)),
                                    _ => stk,
                                }
                            } else { stk }
                        }
                        Instr::IfCons(c1, c2) => {
                            if stk.len() >= 1 {
                                let s = stk.subsequence(0, stk.len() - 1);
                                match stk[stk.len() - 1] {
                                    Value::Cons(h, t) =>
                                        denote(fuel - 1, *c1, s.push_back(*t).push_back(*h)),
                                    Value::Nil => denote(fuel - 1, *c2, s),
                                    _ => stk,
                                }
                            } else { stk }
                        }
                        Instr::Dip(body) => {
                            if stk.len() >= 1 {
                                let t = stk[stk.len() - 1];
                                let s = stk.subsequence(0, stk.len() - 1);
                                denote(fuel - 1, *body, s).push_back(t)
                            } else { stk }
                        }
                    };
                    denote(fuel - 1, *rest, stk1)
                }
            }
        }
    }
}

/// Well-formedness: enough fuel, every branch is well-typed at its stack, and the
/// chosen sub-denotation + the continuation are themselves `safe`.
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
                        Instr::Push(v) =>
                            safe(fuel - 1, *rest, stk.push_back(v)),
                        Instr::If(c1, c2) =>
                            stk.len() >= 1
                            && match stk[stk.len() - 1] {
                                Value::Bool(b) => {
                                    let s = stk.subsequence(0, stk.len() - 1);
                                    let branch = if b { *c1 } else { *c2 };
                                    safe(fuel - 1, branch, s)
                                    && safe(fuel - 1, *rest, denote(fuel - 1, branch, s))
                                }
                                _ => false,
                            },
                        Instr::IfNone(c1, c2) =>
                            stk.len() >= 1
                            && {
                                let s = stk.subsequence(0, stk.len() - 1);
                                match stk[stk.len() - 1] {
                                    Value::None_ =>
                                        safe(fuel - 1, *c1, s)
                                        && safe(fuel - 1, *rest, denote(fuel - 1, *c1, s)),
                                    Value::Some_(x) =>
                                        safe(fuel - 1, *c2, s.push_back(*x))
                                        && safe(fuel - 1, *rest, denote(fuel - 1, *c2, s.push_back(*x))),
                                    _ => false,
                                }
                            },
                        Instr::IfCons(c1, c2) =>
                            stk.len() >= 1
                            && {
                                let s = stk.subsequence(0, stk.len() - 1);
                                match stk[stk.len() - 1] {
                                    Value::Cons(h, t) => {
                                        let s2 = s.push_back(*t).push_back(*h);
                                        safe(fuel - 1, *c1, s2)
                                        && safe(fuel - 1, *rest, denote(fuel - 1, *c1, s2))
                                    }
                                    Value::Nil =>
                                        safe(fuel - 1, *c2, s)
                                        && safe(fuel - 1, *rest, denote(fuel - 1, *c2, s)),
                                    _ => false,
                                }
                            },
                        Instr::Dip(body) =>
                            stk.len() >= 1
                            && {
                                let t = stk[stk.len() - 1];
                                let s = stk.subsequence(0, stk.len() - 1);
                                safe(fuel - 1, *body, s)
                                && safe(fuel - 1, *rest, denote(fuel - 1, *body, s).push_back(t))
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
    if fuel == 0 {
        return Err(Error::OutOfFuel);
    }
    let old = snapshot!(stack@);
    let (instr, rest) = match code {
        Code::Halt => return Ok(()),
        Code::Op(instr, rest) => (instr, rest),
    };
    // Each arm reduces to a single sub-`interp` call (when branching), after which
    // the two facts below hold *with the arm-local discriminant in scope*: the
    // whole-code denotation from `old` equals the tail denotation from the current
    // stack, and the tail is `safe`. Asserting them inside every arm keeps them
    // available on every path after the match.
    match instr {
        Instr::Push(v) => {
            stack.push(clone_value(v));
            proof_assert!(denote(fuel@, *code, *old) == denote(fuel@ - 1, **rest, stack@));
            proof_assert!(safe(fuel@ - 1, **rest, stack@));
        }
        Instr::If(c1, c2) => {
            let top = stack.pop();
            proof_assert!(top == (*old)[(*old).len() - 1]);
            proof_assert!(stack@.ext_eq((*old).subsequence(0, (*old).len() - 1)));
            let b = match top {
                Value::Bool(b) => b,
                _ => return Err(Error::TypeError),
            };
            let branch: &Code = if b { c1 } else { c2 };
            match interp(fuel - 1, branch, stack) {
                Ok(()) => (),
                Err(e) => return Err(e),
            }
            proof_assert!(denote(fuel@, *code, *old) == denote(fuel@ - 1, **rest, stack@));
            proof_assert!(safe(fuel@ - 1, **rest, stack@));
        }
        Instr::IfNone(c1, c2) => {
            let top = stack.pop();
            proof_assert!(top == (*old)[(*old).len() - 1]);
            proof_assert!(stack@.ext_eq((*old).subsequence(0, (*old).len() - 1)));
            let branch: &Code = match top {
                Value::None_ => c1,
                Value::Some_(x) => {
                    stack.push(*x);
                    c2
                }
                _ => return Err(Error::TypeError),
            };
            match interp(fuel - 1, branch, stack) {
                Ok(()) => (),
                Err(e) => return Err(e),
            }
            proof_assert!(denote(fuel@, *code, *old) == denote(fuel@ - 1, **rest, stack@));
            proof_assert!(safe(fuel@ - 1, **rest, stack@));
        }
        Instr::IfCons(c1, c2) => {
            let top = stack.pop();
            proof_assert!(top == (*old)[(*old).len() - 1]);
            proof_assert!(stack@.ext_eq((*old).subsequence(0, (*old).len() - 1)));
            let branch: &Code = match top {
                Value::Cons(h, t) => {
                    stack.push(*t);
                    stack.push(*h);
                    c1
                }
                Value::Nil => c2,
                _ => return Err(Error::TypeError),
            };
            match interp(fuel - 1, branch, stack) {
                Ok(()) => (),
                Err(e) => return Err(e),
            }
            proof_assert!(denote(fuel@, *code, *old) == denote(fuel@ - 1, **rest, stack@));
            proof_assert!(safe(fuel@ - 1, **rest, stack@));
        }
        Instr::Dip(body) => {
            let t = stack.pop();
            proof_assert!(t == (*old)[(*old).len() - 1]);
            proof_assert!(stack@.ext_eq((*old).subsequence(0, (*old).len() - 1)));
            match interp(fuel - 1, body, stack) {
                Ok(()) => (),
                Err(e) => return Err(e),
            }
            stack.push(t);
            proof_assert!(denote(fuel@, *code, *old) == denote(fuel@ - 1, **rest, stack@));
            proof_assert!(safe(fuel@ - 1, **rest, stack@));
        }
    }
    interp(fuel - 1, rest, stack)
}

/// Deep clone of a pushed constant (the real interp shares via `Rc`).
#[trusted]
#[ensures(result == *v)]
fn clone_value(v: &Value) -> Value {
    match v {
        Value::Int(n) => Value::Int(*n),
        Value::Bool(b) => Value::Bool(*b),
        Value::None_ => Value::None_,
        Value::Some_(x) => Value::Some_(Box::new(clone_value(x))),
        Value::Nil => Value::Nil,
        Value::Cons(h, t) => Value::Cons(Box::new(clone_value(h)), Box::new(clone_value(t))),
    }
}
