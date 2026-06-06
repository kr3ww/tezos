//! **G16 — iteration control flow: `LOOP_LEFT`** (`interp ≡ denote`).
//!
//! `LOOP_LEFT` is the second iteration shape: it dispatches on an `Or` value instead
//! of a `Bool` and **carries a payload** through each turn:
//!
//!   `LOOP_LEFT body / (Left a) : S  =>  body / a : S`, then re-check the new top;
//!   `LOOP_LEFT body / (Right b) : S =>  b : S`            (exit, payload kept).
//!
//! It reuses the proven `LOOP` recipe verbatim: fuel-bounded `denote` with the
//! `loopleft_of` self-recursion trick, same-fuel `interp_loopleft` re-entry.
//!
//! SCOPE / HONESTY NOTE (drift audit D1): like the `LOOP` spike, this proves the
//! **iteration semantics** with a *recursive* `interp`/`interp_loopleft`, not the
//! production `Vec<InterpFrame>` / `InterpFrame::LoopLeftBody` work-list. The
//! work-list defunctionalisation is machine-checked (for `DIP`) in
//! `mir-creusot-trampoline-spike`.

use creusot_std::prelude::*;

/// `Or(is_left, payload)` models `Left payload` (`is_left`) / `Right payload`.
pub enum Value { Int(i64), Bool(bool), Or(bool, i64) }
pub enum Instr { Push(Value), LoopLeft(Box<Code>) }
pub enum Code { Halt, Op(Instr, Box<Code>) }

pub enum Error { OutOfFuel, TypeError }

/// `{ LOOP_LEFT body }` — used identically in `denote`, `safe` and the loop frame.
#[logic]
pub fn loopleft_of(body: Code) -> Code {
    pearlite! { Code::Op(Instr::LoopLeft(Box::new(body)), Box::new(Code::Halt)) }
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
                        // inline LOOP_LEFT: dispatch on the Or, push payload, re-enter on Left
                        Instr::LoopLeft(body) => {
                            if stk.len() >= 1 {
                                match stk[stk.len() - 1] {
                                    Value::Or(is_left, payload) => {
                                        let s = stk.subsequence(0, stk.len() - 1).push_back(Value::Int(payload));
                                        if is_left {
                                            denote(fuel - 1, loopleft_of(*body), denote(fuel - 1, *body, s))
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
                Code::Op(instr, rest) => match instr {
                    Instr::Push(v) => safe(fuel - 1, *rest, stk.push_back(v)),
                    Instr::LoopLeft(body) =>
                        stk.len() >= 1
                        && match stk[stk.len() - 1] {
                            Value::Or(is_left, payload) => {
                                let s = stk.subsequence(0, stk.len() - 1).push_back(Value::Int(payload));
                                if is_left {
                                    safe(fuel - 1, *body, s)
                                    && safe(fuel - 1, loopleft_of(*body), denote(fuel - 1, *body, s))
                                    && safe(fuel - 1, *rest,
                                        denote(fuel - 1, loopleft_of(*body), denote(fuel - 1, *body, s)))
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
}

#[trusted]
#[ensures(result == *v)]
fn clone_value(v: &Value) -> Value {
    match v {
        Value::Int(n) => Value::Int(*n),
        Value::Bool(b) => Value::Bool(*b),
        Value::Or(l, p) => Value::Or(*l, *p),
    }
}

/// **The theorem:** the recursive interpreter computes the reference denotation for
/// `PUSH`+`LOOP_LEFT` — re-enter on `Left`, exit on `Right`. (Production's
/// `InterpFrame::LoopLeftBody` is the defunctionalised form of this re-entry.)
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
        Instr::LoopLeft(body) => {
            // same fuel: the loop result is `denote(fuel, loopleft_of(body), ·)`.
            proof_assert!(safe(fuel@, loopleft_of(**body), stack@));
            match interp_loopleft(fuel, body, stack) {
                Ok(()) => (),
                Err(e) => return Err(e),
            }
            proof_assert!(denote(fuel@, *code, *old) == denote(fuel@ - 1, **rest, stack@));
            proof_assert!(safe(fuel@ - 1, **rest, stack@));
        }
    }
    interp(fuel - 1, rest, stack)
}

/// The `LOOP_LEFT` iteration driver: dispatch the `Or`, push payload; on `Left` run
/// body and **re-enter itself**; on `Right` exit. Proven `≡ denote(loopleft_of(body))`.
/// (Production's `InterpFrame::LoopLeftBody` is the defunctionalised form.)
#[requires(safe(fuel@, loopleft_of(*body), stack@))]
#[ensures(match result {
    Ok(()) => (^stack)@ == denote(fuel@, loopleft_of(*body), stack@),
    Err(_) => true,
})]
pub fn interp_loopleft(fuel: usize, body: &Code, stack: &mut Stack) -> Result<(), Error> {
    if fuel == 0 { return Err(Error::OutOfFuel); }
    let old = snapshot!(stack@);
    let top = stack.pop();
    proof_assert!(top == (*old)[(*old).len() - 1]);
    proof_assert!(stack@.ext_eq((*old).subsequence(0, (*old).len() - 1)));
    match top {
        Value::Or(is_left, payload) => {
            stack.push(Value::Int(payload));
            proof_assert!(stack@.ext_eq(
                (*old).subsequence(0, (*old).len() - 1).push_back(Value::Int(payload))));
            if is_left {
                match interp(fuel - 1, body, stack) {
                    Ok(()) => (),
                    Err(e) => return Err(e),
                }
                proof_assert!(safe(fuel@ - 1, loopleft_of(*body), stack@));
                proof_assert!(denote(fuel@, loopleft_of(*body), *old)
                    == denote(fuel@ - 1, loopleft_of(*body), stack@));
                interp_loopleft(fuel - 1, body, stack)
            } else {
                proof_assert!(denote(fuel@, loopleft_of(*body), *old) == stack@);
                Ok(())
            }
        }
        _ => Err(Error::TypeError),
    }
}
