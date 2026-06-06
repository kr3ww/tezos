//! **Unified Michelson interpreter** — the consolidation.
//!
//! One `interp`/`denote`/`safe` covering straight-line opcodes *and* control flow,
//! with `interp ≡ denote` proven once over the whole program. Architecture:
//!
//! - straight-line opcode `op` → `exec_one(stack, op)`, proven `exec_one ≡ step(op)`
//!   (the per-instruction refinement, here unified over one `Value` type);
//! - control opcode (`IF`/`LOOP`/`DIP`) → recursion of `interp` (the G5/G14 pattern).
//!
//! `exec_one ≡ step` (per straight-line op) **+** the control-flow recursion compose
//! to `interp ≡ denote` over the entire `Code`. Adding an opcode = one `step`/`exec_one`
//! arm (straight-line) or one `denote`/`interp` arm (control).
//!
//! This first cut: `DROP` `SWAP` `PUSH` `PAIR` `CAR` `CDR` + `IF` `LOOP` `DIP`.

use creusot_std::prelude::*;

pub enum Value {
    Int(i64),
    Bool(bool),
    Unit,
    Pair(Box<Value>, Box<Value>),
    None_,
    Some_(Box<Value>),
    Left(Box<Value>),
    Right(Box<Value>),
}

/// Straight-line opcodes (no sub-code).
pub enum Op {
    Drop,
    Dup,
    Swap,
    Push(Value),
    Pair,
    Car,
    Cdr,
    None_,
    Some_,
    Left,
    Right,
}

pub enum Instr {
    Simple(Op),
    If(Box<Code>, Box<Code>),
    IfNone(Box<Code>, Box<Code>),
    IfLeft(Box<Code>, Box<Code>),
    Loop(Box<Code>),
    Dip(Box<Code>),
}

pub enum Code {
    Halt,
    Seq(Instr, Box<Code>),
}

pub enum Error {
    OutOfFuel,
    TypeError,
}

// === straight-line reference semantics: one clause per opcode ================

#[logic]
pub fn is_pair(v: Value) -> bool {
    pearlite! { match v { Value::Pair(_, _) => true, _ => false } }
}

#[logic]
pub fn step(op: Op, stk: Seq<Value>) -> Seq<Value> {
    pearlite! {
        match op {
            Op::Drop => stk.subsequence(0, stk.len() - 1),
            Op::Dup => stk.push_back(stk[stk.len() - 1]),
            Op::Swap => stk.subsequence(0, stk.len() - 2)
                .push_back(stk[stk.len() - 1]).push_back(stk[stk.len() - 2]),
            Op::Push(v) => stk.push_back(v),
            Op::Pair => stk.subsequence(0, stk.len() - 2)
                .push_back(Value::Pair(Box::new(stk[stk.len() - 1]), Box::new(stk[stk.len() - 2]))),
            Op::Car => match stk[stk.len() - 1] {
                Value::Pair(l, _) => stk.subsequence(0, stk.len() - 1).push_back(*l),
                _ => stk,
            },
            Op::Cdr => match stk[stk.len() - 1] {
                Value::Pair(_, r) => stk.subsequence(0, stk.len() - 1).push_back(*r),
                _ => stk,
            },
            Op::None_ => stk.push_back(Value::None_),
            Op::Some_ => stk.subsequence(0, stk.len() - 1)
                .push_back(Value::Some_(Box::new(stk[stk.len() - 1]))),
            Op::Left => stk.subsequence(0, stk.len() - 1)
                .push_back(Value::Left(Box::new(stk[stk.len() - 1]))),
            Op::Right => stk.subsequence(0, stk.len() - 1)
                .push_back(Value::Right(Box::new(stk[stk.len() - 1]))),
        }
    }
}

#[logic]
pub fn wf(op: Op, stk: Seq<Value>) -> bool {
    pearlite! {
        match op {
            Op::Drop | Op::Dup => stk.len() >= 1,
            Op::Swap | Op::Pair => stk.len() >= 2,
            Op::Push(_) | Op::None_ => true,
            Op::Car | Op::Cdr => stk.len() >= 1 && is_pair(stk[stk.len() - 1]),
            Op::Some_ | Op::Left | Op::Right => stk.len() >= 1,
        }
    }
}

// === interpreter reference semantics (over the whole program) ================

#[logic]
pub fn loop_of(body: Code) -> Code {
    pearlite! { Code::Seq(Instr::Loop(Box::new(body)), Box::new(Code::Halt)) }
}

#[logic]
#[variant(fuel)]
pub fn denote(fuel: Int, code: Code, stk: Seq<Value>) -> Seq<Value> {
    pearlite! {
        if fuel <= 0 { stk }
        else {
            match code {
                Code::Halt => stk,
                Code::Seq(instr, rest) => {
                    let stk1 = match instr {
                        Instr::Simple(op) => step(op, stk),
                        Instr::If(c1, c2) => {
                            if stk.len() >= 1 {
                                match stk[stk.len() - 1] {
                                    Value::Bool(b) => {
                                        let s = stk.subsequence(0, stk.len() - 1);
                                        if b { denote(fuel - 1, *c1, s) } else { denote(fuel - 1, *c2, s) }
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
                        Instr::IfLeft(c1, c2) => {
                            if stk.len() >= 1 {
                                let s = stk.subsequence(0, stk.len() - 1);
                                match stk[stk.len() - 1] {
                                    Value::Left(x) => denote(fuel - 1, *c1, s.push_back(*x)),
                                    Value::Right(x) => denote(fuel - 1, *c2, s.push_back(*x)),
                                    _ => stk,
                                }
                            } else { stk }
                        }
                        Instr::Loop(body) => {
                            if stk.len() >= 1 {
                                match stk[stk.len() - 1] {
                                    Value::Bool(b) => {
                                        let s = stk.subsequence(0, stk.len() - 1);
                                        if b {
                                            denote(fuel - 1, loop_of(*body), denote(fuel - 1, *body, s))
                                        } else { s }
                                    }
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

#[logic]
#[variant(fuel)]
pub fn safe(fuel: Int, code: Code, stk: Seq<Value>) -> bool {
    pearlite! {
        if fuel <= 0 { false }
        else {
            match code {
                Code::Halt => true,
                Code::Seq(instr, rest) => {
                    match instr {
                        Instr::Simple(op) => wf(op, stk) && safe(fuel - 1, *rest, step(op, stk)),
                        Instr::If(c1, c2) => {
                            stk.len() >= 1
                            && match stk[stk.len() - 1] {
                                Value::Bool(b) => {
                                    let s = stk.subsequence(0, stk.len() - 1);
                                    let branch = if b { *c1 } else { *c2 };
                                    safe(fuel - 1, branch, s)
                                    && safe(fuel - 1, *rest, denote(fuel - 1, branch, s))
                                }
                                _ => false,
                            }
                        }
                        Instr::IfNone(c1, c2) => {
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
                            }
                        }
                        Instr::IfLeft(c1, c2) => {
                            stk.len() >= 1
                            && {
                                let s = stk.subsequence(0, stk.len() - 1);
                                match stk[stk.len() - 1] {
                                    Value::Left(x) =>
                                        safe(fuel - 1, *c1, s.push_back(*x))
                                        && safe(fuel - 1, *rest, denote(fuel - 1, *c1, s.push_back(*x))),
                                    Value::Right(x) =>
                                        safe(fuel - 1, *c2, s.push_back(*x))
                                        && safe(fuel - 1, *rest, denote(fuel - 1, *c2, s.push_back(*x))),
                                    _ => false,
                                }
                            }
                        }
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
                        Instr::Dip(body) => {
                            stk.len() >= 1
                            && {
                                let t = stk[stk.len() - 1];
                                let s = stk.subsequence(0, stk.len() - 1);
                                safe(fuel - 1, *body, s)
                                && safe(fuel - 1, *rest, denote(fuel - 1, *body, s).push_back(t))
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
        Value::Unit => Value::Unit,
        Value::Pair(l, r) => Value::Pair(Box::new(clone_value(l)), Box::new(clone_value(r))),
        Value::None_ => Value::None_,
        Value::Some_(x) => Value::Some_(Box::new(clone_value(x))),
        Value::Left(x) => Value::Left(Box::new(clone_value(x))),
        Value::Right(x) => Value::Right(Box::new(clone_value(x))),
    }
}

// === straight-line handler: proven `exec_one ≡ step` =========================

#[requires(wf(*op, self_@))]
#[ensures((^self_)@ == step(*op, self_@))]
pub fn exec_one(self_: &mut Stack, op: &Op) {
    let old = snapshot!(self_@);
    match op {
        Op::Drop => {
            let _ = self_.pop();
        }
        Op::Swap => {
            let a = self_.pop();
            let b = self_.pop();
            self_.push(a);
            self_.push(b);
        }
        Op::Push(v) => {
            self_.push(clone_value(v));
        }
        Op::Pair => {
            let a = self_.pop();
            let b = self_.pop();
            self_.push(Value::Pair(Box::new(a), Box::new(b)));
        }
        Op::Car => {
            let p = self_.pop();
            match p {
                Value::Pair(l, _r) => self_.push(*l),
                _ => {}
            }
        }
        Op::Cdr => {
            let p = self_.pop();
            match p {
                Value::Pair(_l, r) => self_.push(*r),
                _ => {}
            }
        }
        Op::Dup => {
            let v = self_.pop();
            let c = clone_value(&v);
            self_.push(v);
            self_.push(c);
        }
        Op::None_ => self_.push(Value::None_),
        Op::Some_ => {
            let x = self_.pop();
            self_.push(Value::Some_(Box::new(x)));
        }
        Op::Left => {
            let x = self_.pop();
            self_.push(Value::Left(Box::new(x)));
        }
        Op::Right => {
            let x = self_.pop();
            self_.push(Value::Right(Box::new(x)));
        }
    }
    proof_assert!(self_@.ext_eq(step(*op, *old)));
}

// === the unified interpreter: proven `interp ≡ denote` =======================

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
        Code::Seq(instr, rest) => (instr, rest),
    };
    match instr {
        Instr::Simple(op) => {
            exec_one(stack, op);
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
        Instr::IfLeft(c1, c2) => {
            let top = stack.pop();
            proof_assert!(top == (*old)[(*old).len() - 1]);
            proof_assert!(stack@.ext_eq((*old).subsequence(0, (*old).len() - 1)));
            let branch: &Code = match top {
                Value::Left(x) => {
                    stack.push(*x);
                    c1
                }
                Value::Right(x) => {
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
        Instr::Loop(body) => {
            proof_assert!(safe(fuel@, loop_of(**body), stack@));
            match interp_loop(fuel, body, stack) {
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

/// Runs `{ LOOP body }` to completion: `interp_loop ≡ denote(loop_of(body))`.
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
