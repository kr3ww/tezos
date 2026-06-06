//! **Work-list `MAP` over a list — real `Vec<Frame>` driver (frame #8, `MapListAccum`).**
//!
//! The accumulator mechanism: the `MapFrame` (MIR's `InterpFrame::MapListAccum`)
//! carries BOTH the remaining list AND an output accumulator `acc` being built.
//! Unlike `IterList`, the frame is entered with the previous body's RESULT on the
//! stack top — it **collects** that result (`snoc` it onto `acc`), then either runs
//! the body on the next element or, at `Nil`, emits `LstV(acc)`. Proven
//! `run ≡ denote_frames` for `PUSH`+`MAP`.
//!
//! `denote` unified over `Task = Run(Code) | MapT(Code, Lst, Lst)` (the `MapT(body,
//! remaining, acc)` task = "collect the top result into acc, then map body over
//! remaining"). `acc` is built front-to-back via `snoc` (end-append), faithful to
//! production's `Vec` accumulator (no reverse).

use creusot_std::prelude::*;

pub enum Lst { Nil, Cons(i64, Box<Lst>) }
pub enum Value { Int(i64), Bool(bool), LstV(Lst) }
pub enum Instr { Push(Value), Map(Box<Code>) }
pub enum Code { Halt, Op(Instr, Box<Code>) }

/// Run a `Code`, or `MapT(body, remaining, acc)`: collect the top result into `acc`,
/// then map `body` over `remaining`, emitting the final list.
pub enum Task { Run(Code), MapT(Code, Lst, Lst) }

#[logic]
pub fn as_int(v: Value) -> i64 { pearlite! { match v { Value::Int(n) => n, _ => 0i64 } } }
#[logic]
pub fn is_int(v: Value) -> bool { pearlite! { match v { Value::Int(_) => true, _ => false } } }

/// End-append (`snoc`) on a cons-list — faithful to production's `Vec::push` accumulator.
#[logic]
pub fn snoc(l: Lst, x: i64) -> Lst {
    pearlite! {
        match l {
            Lst::Nil => Lst::Cons(x, Box::new(Lst::Nil)),
            Lst::Cons(h, t) => Lst::Cons(h, Box::new(snoc(*t, x))),
        }
    }
}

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
                                        Value::LstV(l) => {
                                            let s = stk.subsequence(0, stk.len() - 1);
                                            match l {
                                                Lst::Nil => s.push_back(Value::LstV(Lst::Nil)),
                                                Lst::Cons(e, restl) =>
                                                    denote(fuel - 1, Task::MapT(*body, *restl, Lst::Nil),
                                                           denote(fuel - 1, Task::Run(*body), s.push_back(Value::Int(e)))),
                                            }
                                        }
                                        _ => stk,
                                    }
                                } else { stk }
                            }
                        };
                        denote(fuel - 1, Task::Run(*rest), stk1)
                    }
                },
                // entered with the latest body result on top: collect it into acc, continue.
                Task::MapT(body, remaining, acc) => {
                    if stk.len() >= 1 {
                        let r = as_int(stk[stk.len() - 1]);
                        let s = stk.subsequence(0, stk.len() - 1);
                        let acc2 = snoc(acc, r);
                        match remaining {
                            Lst::Nil => s.push_back(Value::LstV(acc2)),
                            Lst::Cons(e, rest) =>
                                denote(fuel - 1, Task::MapT(body, *rest, acc2),
                                       denote(fuel - 1, Task::Run(body), s.push_back(Value::Int(e)))),
                        }
                    } else { stk }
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
                                    match l {
                                        Lst::Nil => safe(fuel - 1, Task::Run(*rest), s.push_back(Value::LstV(Lst::Nil))),
                                        Lst::Cons(e, restl) => {
                                            let s1 = s.push_back(Value::Int(e));
                                            safe(fuel - 1, Task::Run(*body), s1)
                                            && safe(fuel - 1, Task::MapT(*body, *restl, Lst::Nil),
                                                    denote(fuel - 1, Task::Run(*body), s1))
                                            && safe(fuel - 1, Task::Run(*rest),
                                                    denote(fuel - 1, Task::MapT(*body, *restl, Lst::Nil),
                                                           denote(fuel - 1, Task::Run(*body), s1)))
                                        }
                                    }
                                }
                                _ => false,
                            },
                    }
                },
                Task::MapT(body, remaining, acc) =>
                    stk.len() >= 1
                    && is_int(stk[stk.len() - 1])
                    && {
                        let s = stk.subsequence(0, stk.len() - 1);
                        let acc2 = snoc(acc, as_int(stk[stk.len() - 1]));
                        match remaining {
                            Lst::Nil => true,
                            Lst::Cons(e, rest) => {
                                let s1 = s.push_back(Value::Int(e));
                                safe(fuel - 1, Task::Run(body), s1)
                                && safe(fuel - 1, Task::MapT(body, *rest, acc2),
                                        denote(fuel - 1, Task::Run(body), s1))
                            }
                        }
                    }
            }
        }
    }
}

/// **Fuel monotonicity of `denote`** (over `Task`).
#[logic]
#[variant(fuel)]
#[requires(safe(fuel, task, stk))]
#[requires(fuel <= fuel2)]
#[ensures(denote(fuel2, task, stk) == denote(fuel, task, stk))]
pub fn lemma_mono(fuel: Int, fuel2: Int, task: Task, stk: Seq<Value>) {
    pearlite! {
        if fuel <= 0 { () }
        else {
            match task {
                Task::Run(code) => match code {
                    Code::Halt => (),
                    Code::Op(instr, rest) => match instr {
                        Instr::Push(v) => { lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), stk.push_back(v)); }
                        Instr::Map(body) => {
                            if stk.len() >= 1 {
                                match stk[stk.len() - 1] {
                                    Value::LstV(l) => {
                                        let s = stk.subsequence(0, stk.len() - 1);
                                        match l {
                                            Lst::Nil => { lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), s.push_back(Value::LstV(Lst::Nil))); }
                                            Lst::Cons(e, restl) => {
                                                let s1 = s.push_back(Value::Int(e));
                                                lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*body), s1);
                                                let d = denote(fuel - 1, Task::Run(*body), s1);
                                                lemma_mono(fuel - 1, fuel2 - 1, Task::MapT(*body, *restl, Lst::Nil), d);
                                                let stk1 = denote(fuel - 1, Task::MapT(*body, *restl, Lst::Nil), d);
                                                lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), stk1);
                                            }
                                        }
                                    }
                                    _ => (),
                                }
                            } else { () }
                        }
                    }
                },
                Task::MapT(body, remaining, acc) => {
                    if stk.len() >= 1 {
                        let s = stk.subsequence(0, stk.len() - 1);
                        let acc2 = snoc(acc, as_int(stk[stk.len() - 1]));
                        match remaining {
                            Lst::Nil => (),
                            Lst::Cons(e, rest) => {
                                let s1 = s.push_back(Value::Int(e));
                                lemma_mono(fuel - 1, fuel2 - 1, Task::Run(body), s1);
                                let d = denote(fuel - 1, Task::Run(body), s1);
                                lemma_mono(fuel - 1, fuel2 - 1, Task::MapT(body, *rest, acc2), d);
                            }
                        }
                    } else { () }
                }
            }
        }
    }
}

/// **Fuel monotonicity of `safe`** (over `Task`).
#[logic]
#[variant(fuel)]
#[requires(safe(fuel, task, stk))]
#[requires(fuel <= fuel2)]
#[ensures(safe(fuel2, task, stk))]
pub fn lemma_safe_mono(fuel: Int, fuel2: Int, task: Task, stk: Seq<Value>) {
    pearlite! {
        if fuel <= 0 { () }
        else {
            match task {
                Task::Run(code) => match code {
                    Code::Halt => (),
                    Code::Op(instr, rest) => match instr {
                        Instr::Push(v) => { lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), stk.push_back(v)); }
                        Instr::Map(body) => {
                            if stk.len() >= 1 {
                                match stk[stk.len() - 1] {
                                    Value::LstV(l) => {
                                        let s = stk.subsequence(0, stk.len() - 1);
                                        match l {
                                            Lst::Nil => { lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), s.push_back(Value::LstV(Lst::Nil))); }
                                            Lst::Cons(e, restl) => {
                                                let s1 = s.push_back(Value::Int(e));
                                                lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(*body), s1);
                                                lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*body), s1);
                                                let d = denote(fuel - 1, Task::Run(*body), s1);
                                                lemma_safe_mono(fuel - 1, fuel2 - 1, Task::MapT(*body, *restl, Lst::Nil), d);
                                                lemma_mono(fuel - 1, fuel2 - 1, Task::MapT(*body, *restl, Lst::Nil), d);
                                                let stk1 = denote(fuel - 1, Task::MapT(*body, *restl, Lst::Nil), d);
                                                lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), stk1);
                                            }
                                        }
                                    }
                                    _ => (),
                                }
                            } else { () }
                        }
                    }
                },
                Task::MapT(body, remaining, acc) => {
                    if stk.len() >= 1 {
                        let s = stk.subsequence(0, stk.len() - 1);
                        let acc2 = snoc(acc, as_int(stk[stk.len() - 1]));
                        match remaining {
                            Lst::Nil => (),
                            Lst::Cons(e, rest) => {
                                let s1 = s.push_back(Value::Int(e));
                                lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(body), s1);
                                lemma_mono(fuel - 1, fuel2 - 1, Task::Run(body), s1);
                                let d = denote(fuel - 1, Task::Run(body), s1);
                                lemma_safe_mono(fuel - 1, fuel2 - 1, Task::MapT(body, *rest, acc2), d);
                            }
                        }
                    } else { () }
                }
            }
        }
    }
}

// === the real work-list: a `Vec<Frame>` driver =================================

/// `Run(code)` = `NextInstr`; `MapFrame(body, remaining, acc)` = `InterpFrame::MapListAccum`.
pub enum Frame { Run(Box<Code>), MapFrame(Box<Code>, Lst, Lst) }

#[logic]
pub fn denote_frame(fuel: Int, f: Frame, stk: Seq<Value>) -> Seq<Value> {
    pearlite! {
        match f {
            Frame::Run(c) => denote(fuel, Task::Run(*c), stk),
            Frame::MapFrame(body, remaining, acc) => denote(fuel, Task::MapT(*body, remaining, acc), stk),
        }
    }
}

#[logic]
#[variant(frames.len())]
pub fn denote_frames(fuel: Int, frames: Seq<Frame>, stk: Seq<Value>) -> Seq<Value> {
    pearlite! {
        if frames.len() == 0 { stk }
        else {
            denote_frames(fuel, frames.subsequence(0, frames.len() - 1),
                          denote_frame(fuel, frames[frames.len() - 1], stk))
        }
    }
}

#[logic]
pub fn safe_frame(fuel: Int, f: Frame, stk: Seq<Value>) -> bool {
    pearlite! {
        match f {
            Frame::Run(c) => safe(fuel, Task::Run(*c), stk),
            Frame::MapFrame(body, remaining, acc) => safe(fuel, Task::MapT(*body, remaining, acc), stk),
        }
    }
}

#[logic]
#[variant(frames.len())]
pub fn safe_frames(fuel: Int, frames: Seq<Frame>, stk: Seq<Value>) -> bool {
    pearlite! {
        if frames.len() == 0 { true }
        else {
            safe_frame(fuel, frames[frames.len() - 1], stk)
            && safe_frames(fuel, frames.subsequence(0, frames.len() - 1),
                           denote_frame(fuel, frames[frames.len() - 1], stk))
        }
    }
}

#[logic]
#[ensures(denote_frames(fuel, frames.push_back(f), stk)
          == denote_frames(fuel, frames, denote_frame(fuel, f, stk)))]
pub fn lemma_frames_push(fuel: Int, frames: Seq<Frame>, f: Frame, stk: Seq<Value>) {
    pearlite! {
        let pushed = frames.push_back(f);
        proof_assert!(pushed.len() == frames.len() + 1);
        proof_assert!(pushed[pushed.len() - 1] == f);
        proof_assert!(pushed.subsequence(0, pushed.len() - 1).ext_eq(frames));
    }
}

#[logic]
#[ensures(safe_frames(fuel, frames.push_back(f), stk)
          == (safe_frame(fuel, f, stk)
              && safe_frames(fuel, frames, denote_frame(fuel, f, stk))))]
pub fn lemma_safe_frames_push(fuel: Int, frames: Seq<Frame>, f: Frame, stk: Seq<Value>) {
    pearlite! {
        let pushed = frames.push_back(f);
        proof_assert!(pushed.len() == frames.len() + 1);
        proof_assert!(pushed[pushed.len() - 1] == f);
        proof_assert!(pushed.subsequence(0, pushed.len() - 1).ext_eq(frames));
    }
}

/// **One-step unfolds** of `denote` (the SMT does not perform them buried in
/// `run_step`'s context). All empty-body.
#[logic]
#[requires(fuel >= 1)]
#[requires(stk.len() >= 1)]
#[requires(stk[stk.len() - 1] == Value::LstV(Lst::Cons(e, Box::new(restl))))]
#[ensures(denote(fuel, Task::Run(Code::Op(Instr::Map(Box::new(body)), Box::new(rest))), stk)
          == denote(fuel - 1, Task::Run(rest),
                 denote(fuel - 1, Task::MapT(body, restl, Lst::Nil),
                     denote(fuel - 1, Task::Run(body), stk.subsequence(0, stk.len() - 1).push_back(Value::Int(e))))))]
pub fn lemma_map_enter_cons(fuel: Int, body: Code, rest: Code, e: i64, restl: Lst, stk: Seq<Value>) {}

#[logic]
#[requires(fuel >= 1)]
#[requires(stk.len() >= 1)]
#[requires(stk[stk.len() - 1] == Value::LstV(Lst::Nil))]
#[ensures(denote(fuel, Task::Run(Code::Op(Instr::Map(Box::new(body)), Box::new(rest))), stk)
          == denote(fuel - 1, Task::Run(rest),
                 stk.subsequence(0, stk.len() - 1).push_back(Value::LstV(Lst::Nil))))]
pub fn lemma_map_enter_nil(fuel: Int, body: Code, rest: Code, stk: Seq<Value>) {}

#[logic]
#[requires(fuel >= 1)]
#[requires(stk.len() >= 1)]
#[requires(is_int(stk[stk.len() - 1]))]
#[ensures(denote(fuel, Task::MapT(body, Lst::Cons(e, Box::new(rest)), acc), stk)
          == denote(fuel - 1, Task::MapT(body, rest, snoc(acc, as_int(stk[stk.len() - 1]))),
                 denote(fuel - 1, Task::Run(body),
                     stk.subsequence(0, stk.len() - 1).push_back(Value::Int(e)))))]
pub fn lemma_mapt_cons(fuel: Int, body: Code, e: i64, rest: Lst, acc: Lst, stk: Seq<Value>) {}

#[logic]
#[requires(fuel >= 1)]
#[requires(stk.len() >= 1)]
#[requires(is_int(stk[stk.len() - 1]))]
#[ensures(denote(fuel, Task::MapT(body, Lst::Nil, acc), stk)
          == stk.subsequence(0, stk.len() - 1).push_back(Value::LstV(snoc(acc, as_int(stk[stk.len() - 1])))))]
pub fn lemma_mapt_nil(fuel: Int, body: Code, acc: Lst, stk: Seq<Value>) {}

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

/// End-append, proven (mirrors the logic `snoc`).
#[ensures(result == snoc(l, x))]
fn lst_snoc(l: Lst, x: i64) -> Lst {
    match l {
        Lst::Nil => Lst::Cons(x, Box::new(Lst::Nil)),
        Lst::Cons(h, t) => Lst::Cons(h, Box::new(lst_snoc(*t, x))),
    }
}

/// **One work-list step**. Preserves the recursive denotation and safety invariant.
#[requires(frames@.len() >= 1)]
#[requires(safe_frames(*fuel, frames@, stack@))]
#[requires(*fuel >= 1)]
#[ensures(result ==> denote_frames(*fuel, (^frames)@, (^stack)@)
                     == denote_frames(*fuel, frames@, stack@))]
#[ensures(result ==> safe_frames(*fuel, (^frames)@, (^stack)@))]
fn run_step(fuel: Snapshot<Int>, frames: &mut Vec<Frame>, stack: &mut Stack) -> bool {
    let inv = snapshot!(denote_frames(*fuel, frames@, stack@));
    let below = snapshot!(frames@.subsequence(0, frames@.len() - 1));
    let top = snapshot!(frames@[frames@.len() - 1]);
    proof_assert!(frames@.ext_eq((*below).push_back(*top)));
    let fr = frames.pop().unwrap();
    proof_assert!(fr == *top);
    proof_assert!(frames@.ext_eq(*below));
    proof_assert!(safe_frame(*fuel, *top, stack@));
    proof_assert!(safe_frames(*fuel, *below, denote_frame(*fuel, *top, stack@)));
    match fr {
        Frame::Run(code) => match *code {
            Code::Halt => {
                proof_assert!(lemma_frames_push(*fuel, *below, *top, stack@); true);
                proof_assert!(lemma_safe_frames_push(*fuel, *below, *top, stack@); true);
                proof_assert!(denote_frames(*fuel, frames@, stack@) == *inv);
                proof_assert!(safe_frames(*fuel, frames@, stack@));
                true
            }
            Code::Op(instr, rest) => match instr {
                Instr::Push(v) => {
                    let s0 = snapshot!(stack@);
                    let vc = snapshot!(v);
                    let restc = snapshot!(*rest);
                    stack.push(v);
                    frames.push(Frame::Run(rest));
                    proof_assert!(lemma_mono(*fuel - 1, *fuel, Task::Run(*restc), (*s0).push_back(*vc)); true);
                    proof_assert!(lemma_safe_mono(*fuel - 1, *fuel, Task::Run(*restc), (*s0).push_back(*vc)); true);
                    proof_assert!(lemma_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)), (*s0).push_back(*vc)); true);
                    proof_assert!(lemma_safe_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)), (*s0).push_back(*vc)); true);
                    proof_assert!(lemma_frames_push(*fuel, *below, *top, *s0); true);
                    proof_assert!(lemma_safe_frames_push(*fuel, *below, *top, *s0); true);
                    proof_assert!(denote_frames(*fuel, frames@, stack@) == *inv);
                    proof_assert!(safe_frames(*fuel, frames@, stack@));
                    true
                }
                Instr::Map(body) => {
                    let s0 = snapshot!(stack@);
                    let lst = match stack.pop() {
                        Value::LstV(l) => l,
                        _ => return false,
                    };
                    let s = snapshot!(stack@);
                    proof_assert!((*s).ext_eq((*s0).subsequence(0, (*s0).len() - 1)));
                    proof_assert!((*s0)[(*s0).len() - 1] == Value::LstV(lst));
                    let restc = snapshot!(*rest);
                    let bodyc = snapshot!(*body);
                    match lst {
                        Lst::Nil => {
                            stack.push(Value::LstV(Lst::Nil));
                            frames.push(Frame::Run(rest));
                            let s2 = snapshot!(stack@);
                            proof_assert!((*s2).ext_eq((*s).push_back(Value::LstV(Lst::Nil))));
                            proof_assert!(
                                lemma_map_enter_nil(*fuel, *bodyc, *restc, *s0);
                                lemma_mono(*fuel - 1, *fuel, Task::Run(*restc), *s2);
                                lemma_safe_mono(*fuel - 1, *fuel, Task::Run(*restc), *s2);
                                lemma_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)), *s2);
                                lemma_safe_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)), *s2);
                                lemma_frames_push(*fuel, *below, *top, *s0);
                                lemma_safe_frames_push(*fuel, *below, *top, *s0);
                                true);
                            proof_assert!(denote_frames(*fuel, frames@, stack@) == *inv);
                            proof_assert!(safe_frames(*fuel, frames@, stack@));
                        }
                        Lst::Cons(e, restl) => {
                            let ec = e;
                            let restlc = snapshot!(*restl);
                            stack.push(Value::Int(e));
                            let s1 = snapshot!(stack@);
                            proof_assert!((*s1).ext_eq((*s).push_back(Value::Int(ec))));
                            frames.push(Frame::Run(rest));
                            frames.push(Frame::MapFrame(Box::new(clone_code(&body)), *restl, Lst::Nil));
                            let x1 = snapshot!(frames@);
                            frames.push(Frame::Run(Box::new(clone_code(&body))));
                            proof_assert!(
                                lemma_map_enter_cons(*fuel, *bodyc, *restc, ec, *restlc, *s0);
                                lemma_mono(*fuel - 1, *fuel, Task::Run(*bodyc), *s1);
                                lemma_safe_mono(*fuel - 1, *fuel, Task::Run(*bodyc), *s1);
                                lemma_mono(*fuel - 1, *fuel, Task::MapT(*bodyc, *restlc, Lst::Nil),
                                           denote(*fuel - 1, Task::Run(*bodyc), *s1));
                                lemma_safe_mono(*fuel - 1, *fuel, Task::MapT(*bodyc, *restlc, Lst::Nil),
                                           denote(*fuel - 1, Task::Run(*bodyc), *s1));
                                lemma_mono(*fuel - 1, *fuel, Task::Run(*restc),
                                           denote(*fuel - 1, Task::MapT(*bodyc, *restlc, Lst::Nil),
                                               denote(*fuel - 1, Task::Run(*bodyc), *s1)));
                                lemma_safe_mono(*fuel - 1, *fuel, Task::Run(*restc),
                                           denote(*fuel - 1, Task::MapT(*bodyc, *restlc, Lst::Nil),
                                               denote(*fuel - 1, Task::Run(*bodyc), *s1)));
                                true);
                            proof_assert!(
                                lemma_frames_push(*fuel, *x1, Frame::Run(Box::new(*bodyc)), *s1);
                                lemma_safe_frames_push(*fuel, *x1, Frame::Run(Box::new(*bodyc)), *s1);
                                lemma_frames_push(*fuel, (*below).push_back(Frame::Run(Box::new(*restc))),
                                    Frame::MapFrame(Box::new(*bodyc), *restlc, Lst::Nil),
                                    denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1));
                                lemma_safe_frames_push(*fuel, (*below).push_back(Frame::Run(Box::new(*restc))),
                                    Frame::MapFrame(Box::new(*bodyc), *restlc, Lst::Nil),
                                    denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1));
                                lemma_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)),
                                    denote_frame(*fuel, Frame::MapFrame(Box::new(*bodyc), *restlc, Lst::Nil),
                                        denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1)));
                                lemma_safe_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)),
                                    denote_frame(*fuel, Frame::MapFrame(Box::new(*bodyc), *restlc, Lst::Nil),
                                        denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1)));
                                lemma_frames_push(*fuel, *below, *top, *s0);
                                lemma_safe_frames_push(*fuel, *below, *top, *s0);
                                true);
                            proof_assert!(denote_frames(*fuel, frames@, stack@) == *inv);
                            proof_assert!(safe_frames(*fuel, frames@, stack@));
                        }
                    }
                    true
                }
            },
        },
        Frame::MapFrame(body, remaining, acc) => {
            let s0 = snapshot!(stack@);
            let bodyc = snapshot!(*body);
            let accc = snapshot!(acc);
            let r = match stack.pop() {
                Value::Int(rv) => rv,
                _ => return false,
            };
            let s = snapshot!(stack@);
            proof_assert!((*s).ext_eq((*s0).subsequence(0, (*s0).len() - 1)));
            proof_assert!((*s0)[(*s0).len() - 1] == Value::Int(r) && as_int((*s0)[(*s0).len() - 1]) == r);
            let acc2 = lst_snoc(acc, r);
            let acc2c = snapshot!(snoc(*accc, r));
            match remaining {
                Lst::Nil => {
                    stack.push(Value::LstV(acc2));
                    let s2 = snapshot!(stack@);
                    proof_assert!((*s2).ext_eq((*s).push_back(Value::LstV(*acc2c))));
                    proof_assert!(
                        lemma_mapt_nil(*fuel, *bodyc, *accc, *s0);
                        lemma_frames_push(*fuel, *below, *top, *s0);
                        lemma_safe_frames_push(*fuel, *below, *top, *s0);
                        denote_frame(*fuel, *top, *s0) == *s2;
                        true);
                    proof_assert!(denote_frames(*fuel, frames@, stack@) == *inv);
                    proof_assert!(safe_frames(*fuel, frames@, stack@));
                    true
                }
                Lst::Cons(e, rest) => {
                    let ec = e;
                    let restc = snapshot!(*rest);
                    stack.push(Value::Int(e));
                    let s1 = snapshot!(stack@);
                    proof_assert!((*s1).ext_eq((*s).push_back(Value::Int(ec))));
                    frames.push(Frame::MapFrame(Box::new(clone_code(&body)), *rest, acc2));
                    let x1 = snapshot!(frames@);
                    frames.push(Frame::Run(Box::new(clone_code(&body))));
                    proof_assert!(
                        lemma_mapt_cons(*fuel, *bodyc, ec, *restc, *accc, *s0);
                        lemma_mono(*fuel - 1, *fuel, Task::Run(*bodyc), *s1);
                        lemma_safe_mono(*fuel - 1, *fuel, Task::Run(*bodyc), *s1);
                        lemma_mono(*fuel - 1, *fuel, Task::MapT(*bodyc, *restc, *acc2c),
                                   denote(*fuel - 1, Task::Run(*bodyc), *s1));
                        lemma_safe_mono(*fuel - 1, *fuel, Task::MapT(*bodyc, *restc, *acc2c),
                                   denote(*fuel - 1, Task::Run(*bodyc), *s1));
                        true);
                    proof_assert!(
                        lemma_frames_push(*fuel, *x1, Frame::Run(Box::new(*bodyc)), *s1);
                        lemma_safe_frames_push(*fuel, *x1, Frame::Run(Box::new(*bodyc)), *s1);
                        lemma_frames_push(*fuel, *below, Frame::MapFrame(Box::new(*bodyc), *restc, *acc2c),
                            denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1));
                        lemma_safe_frames_push(*fuel, *below, Frame::MapFrame(Box::new(*bodyc), *restc, *acc2c),
                            denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1));
                        lemma_frames_push(*fuel, *below, *top, *s0);
                        lemma_safe_frames_push(*fuel, *below, *top, *s0);
                        true);
                    proof_assert!(denote_frames(*fuel, frames@, stack@) == *inv);
                    proof_assert!(safe_frames(*fuel, frames@, stack@));
                    true
                }
            }
        }
    }
}

/// **THE WORK-LIST THEOREM (MAP).** The real `Vec<Frame>` driver — with the
/// accumulator-carrying `MapFrame` — computes the recursive denotation for `PUSH`+`MAP`.
#[variant(n)]
#[requires(safe_frames(*fuel, frames@, stack@))]
#[requires(*fuel >= 1)]
#[ensures(result ==> (^stack)@ == denote_frames(*fuel, frames@, stack@) && (^frames)@.len() == 0)]
pub fn run(n: usize, fuel: Snapshot<Int>, frames: &mut Vec<Frame>, stack: &mut Stack) -> bool {
    if frames.len() == 0 {
        proof_assert!(denote_frames(*fuel, frames@, stack@) == stack@);
        return true;
    }
    if n == 0 {
        return false;
    }
    let inv = snapshot!(denote_frames(*fuel, frames@, stack@));
    if !run_step(fuel, frames, stack) {
        return false;
    }
    proof_assert!(denote_frames(*fuel, frames@, stack@) == *inv);
    run(n - 1, fuel, frames, stack)
}
