//! **G17 — iteration over collections: `ITER`** (`interp ≡ denote`).
//!
//! `ITER body` consumes a list and runs `body` once per element, front to back:
//!   `ITER body / (e1 :: e2 :: … :: []) : S  =>  body / e1 : S ; body / e2 : … ; …`
//!
//! SCOPE / HONESTY NOTE (see the drift audit): this proves the **iteration
//! semantics** — a *recursive* `interp`/`interp_iter` is shown equal to the
//! reference `denote`. It does NOT model the production `Vec<InterpFrame>` work-list
//! / `InterpFrame::IterList` defunctionalisation; that work-list mechanism is
//! machine-checked separately (for `DIP`) in `mir-creusot-trampoline-spike`. So the
//! claim here is "ITER computes the reference fold", not "the work-list driver's
//! IterList path is frame-order-correct".
//!
//! `ITER` is the awkward iteration shape: it is driven by *data* (the list), so a
//! naive `denote ∘ iter` is mutually recursive (forbidden in Creusot logic) and a
//! code-concatenation encoding hits fuel/append composition. We sidestep both by
//! unifying "run a code" and "iterate a body over a list" into ONE fuel-variant
//! `denote` over a `Task` — exactly how production's work-list interleaves
//! `NextInstr` and `IterList` frames.

use creusot_std::prelude::*;

pub enum Lst { Nil, Cons(i64, Box<Lst>) }
pub enum Value { Int(i64), Bool(bool), LstV(Lst) }
pub enum Instr { Push(Value), Iter(Box<Code>) }
pub enum Code { Halt, Op(Instr, Box<Code>) }

/// A unit of work: run a `Code`, or iterate `body` over the remaining `Lst`.
/// One type ⇒ `denote` is a single (non-mutual) fuel-variant recursion.
pub enum Task { Run(Code), IterT(Code, Lst) }

pub enum Error { OutOfFuel, TypeError }

#[logic]
#[variant(fuel)]
pub fn denote(fuel: Int, task: Task, stk: Seq<Value>) -> Seq<Value> {
    pearlite! {
        if fuel <= 0 { stk }
        else {
            match task {
                Task::Run(code) => match code {
                    Code::Halt => stk,
                    Code::Op(instr, rest) => {
                        let stk1 = match instr {
                            Instr::Push(v) => stk.push_back(v),
                            // ITER: pop the list, iterate body over it, then continue
                            Instr::Iter(body) => {
                                if stk.len() >= 1 {
                                    match stk[stk.len() - 1] {
                                        Value::LstV(l) =>
                                            denote(fuel - 1, Task::IterT(*body, l),
                                                   stk.subsequence(0, stk.len() - 1)),
                                        _ => stk,
                                    }
                                } else { stk }
                            }
                        };
                        denote(fuel - 1, Task::Run(*rest), stk1)
                    }
                },
                // iterate body over the list: push head, run body, recurse on tail
                Task::IterT(body, l) => match l {
                    Lst::Nil => stk,
                    Lst::Cons(h, t) =>
                        denote(fuel - 1, Task::IterT(body, *t),
                               denote(fuel - 1, Task::Run(body), stk.push_back(Value::Int(h)))),
                }
            }
        }
    }
}

#[logic]
#[variant(fuel)]
pub fn safe(fuel: Int, task: Task, stk: Seq<Value>) -> bool {
    pearlite! {
        if fuel <= 0 { false }
        else {
            match task {
                Task::Run(code) => match code {
                    Code::Halt => true,
                    Code::Op(instr, rest) => match instr {
                        Instr::Push(v) => safe(fuel - 1, Task::Run(*rest), stk.push_back(v)),
                        Instr::Iter(body) =>
                            stk.len() >= 1
                            && match stk[stk.len() - 1] {
                                Value::LstV(l) => {
                                    let s = stk.subsequence(0, stk.len() - 1);
                                    safe(fuel - 1, Task::IterT(*body, l), s)
                                    && safe(fuel - 1, Task::Run(*rest),
                                            denote(fuel - 1, Task::IterT(*body, l), s))
                                }
                                _ => false,
                            },
                    }
                },
                Task::IterT(body, l) => match l {
                    Lst::Nil => true,
                    Lst::Cons(h, t) => {
                        let s1 = stk.push_back(Value::Int(h));
                        safe(fuel - 1, Task::Run(body), s1)
                        && safe(fuel - 1, Task::IterT(body, *t),
                                denote(fuel - 1, Task::Run(body), s1))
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
        Instr::Push(v) => Instr::Push(clone_value(v)),
        Instr::Iter(b) => Instr::Iter(Box::new(clone_code(b))),
    }
}
#[trusted]
#[ensures(result == *v)]
fn clone_value(v: &Value) -> Value {
    match v {
        Value::Int(n) => Value::Int(*n),
        Value::Bool(b) => Value::Bool(*b),
        Value::LstV(l) => Value::LstV(clone_lst(l)),
    }
}
#[trusted]
#[ensures(result == *l)]
fn clone_lst(l: &Lst) -> Lst {
    match l { Lst::Nil => Lst::Nil, Lst::Cons(h, t) => Lst::Cons(*h, Box::new(clone_lst(t))) }
}

/// **The theorem (Run task):** the recursive interpreter computes the reference
/// denotation for `PUSH`+`ITER`.
#[requires(safe(fuel@, Task::Run(*code), stack@))]
#[ensures(match result {
    Ok(()) => (^stack)@ == denote(fuel@, Task::Run(*code), stack@),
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
            proof_assert!(denote(fuel@, Task::Run(*code), *old)
                == denote(fuel@ - 1, Task::Run(**rest), stack@));
            proof_assert!(safe(fuel@ - 1, Task::Run(**rest), stack@));
        }
        Instr::Iter(body) => {
            let lst = match stack.pop() {
                Value::LstV(l) => l,
                _ => return Err(Error::TypeError),
            };
            proof_assert!(Value::LstV(lst) == (*old)[(*old).len() - 1]);
            proof_assert!(stack@.ext_eq((*old).subsequence(0, (*old).len() - 1)));
            // fuel-1: the unified `denote` runs the IterT task at `fuel-1` (no
            // `loop_of` wrapper, unlike LOOP), so the iteration result is
            // `denote(fuel-1, IterT(body, l), s)`.
            proof_assert!(safe(fuel@ - 1, Task::IterT(**body, lst), stack@));
            match interp_iter(fuel - 1, body, &lst, stack) {
                Ok(()) => (),
                Err(e) => return Err(e),
            }
            proof_assert!(denote(fuel@, Task::Run(*code), *old)
                == denote(fuel@ - 1, Task::Run(**rest), stack@));
            proof_assert!(safe(fuel@ - 1, Task::Run(**rest), stack@));
        }
    }
    interp(fuel - 1, rest, stack)
}

/// **The theorem (IterT task):** iterate `body` over `lst`, structural on the list.
#[requires(safe(fuel@, Task::IterT(*body, *lst), stack@))]
#[ensures(match result {
    Ok(()) => (^stack)@ == denote(fuel@, Task::IterT(*body, *lst), stack@),
    Err(_) => true,
})]
pub fn interp_iter(fuel: usize, body: &Code, lst: &Lst, stack: &mut Stack) -> Result<(), Error> {
    if fuel == 0 { return Err(Error::OutOfFuel); }
    match lst {
        Lst::Nil => {
            proof_assert!(denote(fuel@, Task::IterT(*body, *lst), stack@) == stack@);
            Ok(())
        }
        Lst::Cons(h, t) => {
            let old = snapshot!(stack@);
            stack.push(Value::Int(*h));
            proof_assert!(stack@.ext_eq((*old).push_back(Value::Int(*h))));
            match interp(fuel - 1, body, stack) {
                Ok(()) => (),
                Err(e) => return Err(e),
            }
            proof_assert!(safe(fuel@ - 1, Task::IterT(*body, **t), stack@));
            proof_assert!(denote(fuel@, Task::IterT(*body, *lst), *old)
                == denote(fuel@ - 1, Task::IterT(*body, **t), stack@));
            interp_iter(fuel - 1, body, t, stack)
        }
    }
}
