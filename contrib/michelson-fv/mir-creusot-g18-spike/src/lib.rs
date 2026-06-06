//! **G18 — iteration over collections: `MAP`** (`interp ≡ denote`).
//!
//! `MAP body` runs `body` once per list element (body: `elem :: S -> result :: S`)
//! and collects the results into a NEW list, preserving order:
//!   `MAP body / [e1,…,en] : S  =>  [f(e1),…,f(en)] : S`   where `f = denote(body)`.
//!
//! Completes the iteration family (`LOOP`/`LOOP_LEFT`/`ITER`/`MAP`). Like `ITER` it
//! uses the unified `Task` denote (single fuel-variant recursion, no mutual
//! recursion / fuel-append). The new content vs `ITER`: each turn pops `body`'s
//! result and the output list is rebuilt structurally (`Cons(r, mapped_tail)`).
//!
//! SCOPE / HONESTY NOTE (drift audit D1): proves the iteration *semantics* with a
//! recursive `interp`; the production `Vec<InterpFrame>` / `MapListAccum` work-list
//! is not modelled here (work-list defunctionalisation is machine-checked for `DIP`
//! in `trampoline-spike`; its `LOOP` crux in `worklist-loop-spike`).

use creusot_std::prelude::*;

pub enum Lst { Nil, Cons(i64, Box<Lst>) }
pub enum Value { Int(i64), Bool(bool), LstV(Lst) }
pub enum Instr { Push(Value), Map(Box<Code>) }
pub enum Code { Halt, Op(Instr, Box<Code>) }

/// Run a `Code`, or map `body` over the remaining `Lst` (building the output list).
pub enum Task { Run(Code), MapT(Code, Lst) }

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
                            Instr::Map(body) => {
                                if stk.len() >= 1 {
                                    match stk[stk.len() - 1] {
                                        Value::LstV(l) =>
                                            denote(fuel - 1, Task::MapT(*body, l),
                                                   stk.subsequence(0, stk.len() - 1)),
                                        _ => stk,
                                    }
                                } else { stk }
                            }
                        };
                        denote(fuel - 1, Task::Run(*rest), stk1)
                    }
                },
                // map body over the list: empty ⇒ push []; cons ⇒ run body on the head,
                // pop the result r, map the tail, then prepend r to the mapped tail.
                Task::MapT(body, l) => match l {
                    Lst::Nil => stk.push_back(Value::LstV(Lst::Nil)),
                    Lst::Cons(h, t) => {
                        let stk1 = denote(fuel - 1, Task::Run(body), stk.push_back(Value::Int(h)));
                        if stk1.len() >= 1 {
                            match stk1[stk1.len() - 1] {
                                Value::Int(r) => {
                                    let stk2 = stk1.subsequence(0, stk1.len() - 1);
                                    let stk3 = denote(fuel - 1, Task::MapT(body, *t), stk2);
                                    if stk3.len() >= 1 {
                                        match stk3[stk3.len() - 1] {
                                            Value::LstV(ml) =>
                                                stk3.subsequence(0, stk3.len() - 1)
                                                    .push_back(Value::LstV(Lst::Cons(r, Box::new(ml)))),
                                            _ => stk3,
                                        }
                                    } else { stk3 }
                                }
                                _ => stk1,
                            }
                        } else { stk1 }
                    }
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
                        Instr::Map(body) =>
                            stk.len() >= 1
                            && match stk[stk.len() - 1] {
                                Value::LstV(l) => {
                                    let s = stk.subsequence(0, stk.len() - 1);
                                    safe(fuel - 1, Task::MapT(*body, l), s)
                                    && safe(fuel - 1, Task::Run(*rest),
                                            denote(fuel - 1, Task::MapT(*body, l), s))
                                }
                                _ => false,
                            },
                    }
                },
                Task::MapT(body, l) => match l {
                    Lst::Nil => true,
                    Lst::Cons(h, t) => {
                        let s1 = stk.push_back(Value::Int(h));
                        safe(fuel - 1, Task::Run(body), s1)
                        && {
                            let stk1 = denote(fuel - 1, Task::Run(body), s1);
                            stk1.len() >= 1
                            && match stk1[stk1.len() - 1] {
                                Value::Int(_) => {
                                    let stk2 = stk1.subsequence(0, stk1.len() - 1);
                                    safe(fuel - 1, Task::MapT(body, *t), stk2)
                                    && {
                                        let stk3 = denote(fuel - 1, Task::MapT(body, *t), stk2);
                                        stk3.len() >= 1
                                        && match stk3[stk3.len() - 1] {
                                            Value::LstV(_) => true,
                                            _ => false,
                                        }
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
        Instr::Map(b) => Instr::Map(Box::new(clone_code(b))),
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

/// **The theorem (Run task):** `PUSH`+`MAP`, recursive interpreter ≡ reference denote.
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
        Instr::Map(body) => {
            let lst = match stack.pop() {
                Value::LstV(l) => l,
                _ => return Err(Error::TypeError),
            };
            proof_assert!(Value::LstV(lst) == (*old)[(*old).len() - 1]);
            proof_assert!(stack@.ext_eq((*old).subsequence(0, (*old).len() - 1)));
            proof_assert!(safe(fuel@ - 1, Task::MapT(**body, lst), stack@));
            match interp_map(fuel - 1, body, &lst, stack) {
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

/// **The theorem (MapT task):** map `body` over `lst`, structural on the list,
/// rebuilding the output list `Cons(r, mapped_tail)`.
#[requires(safe(fuel@, Task::MapT(*body, *lst), stack@))]
#[ensures(match result {
    Ok(()) => (^stack)@ == denote(fuel@, Task::MapT(*body, *lst), stack@),
    Err(_) => true,
})]
pub fn interp_map(fuel: usize, body: &Code, lst: &Lst, stack: &mut Stack) -> Result<(), Error> {
    if fuel == 0 { return Err(Error::OutOfFuel); }
    match lst {
        Lst::Nil => {
            stack.push(Value::LstV(Lst::Nil));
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
            // stack@ == denote(fuel-1, Run(body), old.push(Int(h))) =: stk1
            let stk1 = snapshot!(stack@);
            let r = match stack.pop() {
                Value::Int(r) => r,
                _ => return Err(Error::TypeError),
            };
            proof_assert!(Value::Int(r) == (*stk1)[(*stk1).len() - 1]);
            proof_assert!(stack@.ext_eq((*stk1).subsequence(0, (*stk1).len() - 1)));
            proof_assert!(safe(fuel@ - 1, Task::MapT(*body, **t), stack@));
            match interp_map(fuel - 1, body, t, stack) {
                Ok(()) => (),
                Err(e) => return Err(e),
            }
            // stack@ == denote(fuel-1, MapT(body, t), stk2) =: stk3
            let stk3 = snapshot!(stack@);
            let ml = match stack.pop() {
                Value::LstV(ml) => ml,
                _ => return Err(Error::TypeError),
            };
            proof_assert!(Value::LstV(ml) == (*stk3)[(*stk3).len() - 1]);
            proof_assert!(stack@.ext_eq((*stk3).subsequence(0, (*stk3).len() - 1)));
            stack.push(Value::LstV(Lst::Cons(r, Box::new(ml))));
            proof_assert!(denote(fuel@, Task::MapT(*body, *lst), *old) == stack@);
            Ok(())
        }
    }
}
