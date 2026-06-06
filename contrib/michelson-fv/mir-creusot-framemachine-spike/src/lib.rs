//! **De-risk: iteration control flow — `LOOP` (`interp ≡ denote`).**
//!
//! SCOPE / HONESTY NOTE (drift audit D1): this proves the **`LOOP` iteration
//! semantics** — a *recursive* `interp`/`interp_loop` is shown equal to the
//! reference `denote`. It does **not** model production's `Vec<InterpFrame>`
//! work-list / `InterpFrame::LoopBody` defunctionalisation. The work-list
//! mechanism itself (frames re-pushed onto a `Vec`, frame ordering) is
//! machine-checked separately — for `DIP` — in `mir-creusot-trampoline-spike`,
//! which runs a real `Vec<Frame>` driver. So the claim here is "LOOP computes the
//! reference fixpoint", NOT "the work-list driver's LoopBody frame ordering is
//! correct". Folding LOOP into the real work-list is the obvious next step and
//! combines these two proven pieces; it is not separately machine-checked yet.
//!
//! `LOOP` is non-structural, so `denote` is fuel-bounded with the `loop_of`
//! self-recursion trick (from the recursive-`LOOP` spike G14); the same-fuel
//! `interp_loop` re-entry is the iteration driver.

use creusot_std::prelude::*;

pub enum Value { Int(i64), Bool(bool) }
pub enum Instr { Push(Value), Loop(Box<Code>) }
pub enum Code { Halt, Op(Instr, Box<Code>) }

pub enum Error { OutOfFuel, TypeError }

/// `{ LOOP body }` — used identically in `denote`, `safe` and the loop frame.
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
                        // inline loop: inspect guard, run body, re-enter on loop_of(body)
                        Instr::Loop(body) => {
                            if stk.len() >= 1 {
                                match stk[stk.len() - 1] {
                                    Value::Bool(b) => {
                                        let s = stk.subsequence(0, stk.len() - 1);
                                        if b { denote(fuel - 1, loop_of(*body), denote(fuel - 1, *body, s)) }
                                        else { s }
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
                Code::Op(instr, rest) => match instr {
                    Instr::Push(v) => safe(fuel - 1, *rest, stk.push_back(v)),
                    Instr::Loop(body) =>
                        stk.len() >= 1
                        && match stk[stk.len() - 1] {
                            Value::Bool(b) => {
                                let s = stk.subsequence(0, stk.len() - 1);
                                if b {
                                    safe(fuel - 1, *body, s)
                                    && safe(fuel - 1, loop_of(*body), denote(fuel - 1, *body, s))
                                    && safe(fuel - 1, *rest,
                                        denote(fuel - 1, loop_of(*body), denote(fuel - 1, *body, s)))
                                } else { safe(fuel - 1, *rest, s) }
                            }
                            _ => false,
                        },
                }
            }
        }
    }
}

pub struct Stack(Vec<Value>);
impl View for Stack {
    type ViewTy = Seq<Value>;
    #[logic]
    fn view(self) -> Seq<Value> { pearlite! { self.0@ } }
}
impl Stack {
    #[ensures((^self)@ == self@.push_back(v))]
    fn push(&mut self, v: Value) { self.0.push(v); }
    #[requires(self@.len() > 0)]
    #[ensures(result == self@[self@.len() - 1])]
    #[ensures(self@ == (^self)@.push_back(result))]
    fn pop(&mut self) -> Value { self.0.pop().unwrap() }
    #[ensures(result@ == self@.len())]
    fn len(&self) -> usize { self.0.len() }
}

#[trusted]
#[ensures(result == *c)]
fn clone_code(c: &Code) -> Code {
    match c {
        Code::Halt => Code::Halt,
        Code::Op(i, k) => Code::Op(clone_instr(i), Box::new(clone_code(k))),
    }
}
#[trusted]
#[ensures(result == *i)]
fn clone_instr(i: &Instr) -> Instr {
    match i {
        Instr::Push(Value::Int(n)) => Instr::Push(Value::Int(*n)),
        Instr::Push(Value::Bool(b)) => Instr::Push(Value::Bool(*b)),
        Instr::Loop(b) => Instr::Loop(Box::new(clone_code(b))),
    }
}

/// **The de-risk theorem:** the recursive interpreter computes the reference
/// denotation for `PUSH`+`LOOP`. (`interp_loop` re-checks the guard and re-enters
/// itself — the production work-list realises this as a self-re-pushed `LoopBody`
/// frame; here it is direct recursion, see the module-level scope note.)
#[requires(safe(fuel@, *code, stack@))]
#[ensures(match result {
    Ok(()) => (^stack)@ == denote(fuel@, *code, stack@),
    Err(_) => true,
})]
pub fn interp(fuel: usize, code: &Code, stack: &mut Stack) -> Result<(), Error> {
    if fuel == 0 { return Err(Error::OutOfFuel); }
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
            // iteration via the recursive `interp_loop`. Same `fuel` (the loop
            // result is `denote(fuel, loop_of(body), ·)`).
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

/// The loop iteration driver: re-check guard; if true, run body and **re-enter
/// itself**; if false, exit. Proven `≡ denote(loop_of(body))`. (Production's
/// `InterpFrame::LoopBody` is the defunctionalised form of this re-entry.)
#[requires(safe(fuel@, loop_of(*body), stack@))]
#[ensures(match result {
    Ok(()) => (^stack)@ == denote(fuel@, loop_of(*body), stack@),
    Err(_) => true,
})]
pub fn interp_loop(fuel: usize, body: &Code, stack: &mut Stack) -> Result<(), Error> {
    if fuel == 0 { return Err(Error::OutOfFuel); }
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

#[trusted]
#[ensures(result == *v)]
fn clone_value(v: &Value) -> Value {
    match v { Value::Int(n) => Value::Int(*n), Value::Bool(b) => Value::Bool(*b) }
}
