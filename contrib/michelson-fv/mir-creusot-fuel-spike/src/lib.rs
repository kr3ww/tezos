//! Creusot spike — **fuel-recursive interpreter with control-flow re-entry**,
//! proven to **terminate**.
//!
//! The last structural unknown for the *complete* interpreter: instructions
//! whose handler re-enters the interpreter on sub-code (`EXEC` a lambda, `LOOP`,
//! `ITER`, `DIP`). These do not terminate structurally (a lambda body is
//! arbitrary code popped from the stack), so the interpreter needs **fuel** — the
//! Creusot analogue of Aeneas's `-use-fuel`.
//!
//! Here `interp` recurses on the program tail AND, for `EXEC`, on a lambda body
//! from the stack — both with `fuel - 1`. Creusot proves termination from
//! `#[check(terminates)] #[variant(fuel@)]`: the fuel measure strictly decreases.

use creusot_std::prelude::*;
use std::rc::Rc;

pub enum Value {
    Int(i64),
    Lambda(Rc<Code>),
}

pub enum Instr {
    Push(i64),
    PushLam(Rc<Code>),
    Add,
    Exec,
}

/// Code as a positive cons-list (avoids the slice-recursion wall, TZX-151).
pub enum Code {
    Halt,
    Op(Instr, Rc<Code>),
}

pub enum Error {
    OutOfFuel,
    Underflow,
    TypeError,
}

pub struct Stack(Vec<Rc<Value>>);

impl Stack {
    #[check(terminates)]
    fn push(&mut self, v: Rc<Value>) {
        self.0.push(v);
    }

    #[check(terminates)]
    fn pop(&mut self) -> Result<Rc<Value>, Error> {
        match self.0.pop() {
            Some(v) => Ok(v),
            None => Err(Error::Underflow),
        }
    }
}

/// Fuel-recursive interpreter, **proven terminating**. `EXEC` re-enters `interp`
/// on a lambda body popped from the stack; the program continues via the tail.
/// `?` is avoided (its `Try` desugaring is not terminates-checked); errors are
/// propagated by explicit `match`.
#[check(terminates)]
#[variant(fuel@)]
pub fn interp(fuel: usize, code: &Code, stack: &mut Stack) -> Result<(), Error> {
    if fuel == 0 {
        return Err(Error::OutOfFuel);
    }
    let (instr, rest) = match code {
        Code::Halt => return Ok(()),
        Code::Op(instr, rest) => (instr, rest),
    };
    match instr {
        Instr::Push(n) => {
            stack.push(Rc::new(Value::Int(*n)));
        }
        Instr::PushLam(body) => {
            stack.push(Rc::new(Value::Lambda(body.clone())));
        }
        Instr::Add => {
            let a = match stack.pop() {
                Ok(v) => v,
                Err(e) => return Err(e),
            };
            let b = match stack.pop() {
                Ok(v) => v,
                Err(e) => return Err(e),
            };
            let r = match (a.as_ref(), b.as_ref()) {
                (Value::Int(x), Value::Int(y)) => Value::Int(x.wrapping_add(*y)),
                _ => return Err(Error::TypeError),
            };
            stack.push(Rc::new(r));
        }
        Instr::Exec => {
            let f = match stack.pop() {
                Ok(v) => v,
                Err(e) => return Err(e),
            };
            match f.as_ref() {
                Value::Lambda(body) => match interp(fuel - 1, body, stack) {
                    Ok(()) => (),
                    Err(e) => return Err(e),
                },
                _ => return Err(Error::TypeError),
            }
        }
    }
    interp(fuel - 1, rest, stack)
}
