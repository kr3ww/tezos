//! **Work-list `ITER` over a list — real `Vec<Frame>` driver (frame #5, `IterList`).**
//!
//! The first *genuinely new* control mechanism vs the loop frames: the `IterFrame`
//! (MIR's `InterpFrame::IterList`) carries **iteration STATE** — the remaining list —
//! not just a `body`. Each step consumes the head, runs the body on it, and re-pushes
//! itself with the tail; at `Nil` it completes. Proven `run ≡ denote_frames` for
//! `PUSH`+`ITER`.
//!
//! Because the iteration state cannot be expressed as a plain `Code` (the loop frames
//! used the `loop_of(body) = Op(Loop(body),Halt)` trick), `denote` is unified over a
//! `Task = Run(Code) | IterT(Code, Lst)` (single fuel-variant recursion, à la g17).
//! `denote_frame(IterFrame(body, lst)) = denote(IterT(body, lst))`.

use creusot_std::prelude::*;

pub enum Lst { Nil, Cons(i64, Box<Lst>) }
pub enum Value { Int(i64), Bool(bool), LstV(Lst) }
pub enum Instr { Push(Value), Iter(Box<Code>) }
pub enum Code { Halt, Op(Instr, Box<Code>) }

/// Run a `Code`, or iterate `body` over the remaining `Lst` (the iteration state).
pub enum Task { Run(Code), IterT(Code, Lst) }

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
                        Instr::Push(v) => {
                            lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), stk.push_back(v));
                        }
                        Instr::Iter(body) => {
                            if stk.len() >= 1 {
                                match stk[stk.len() - 1] {
                                    Value::LstV(l) => {
                                        let s = stk.subsequence(0, stk.len() - 1);
                                        lemma_mono(fuel - 1, fuel2 - 1, Task::IterT(*body, l), s);
                                        let stk1 = denote(fuel - 1, Task::IterT(*body, l), s);
                                        lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), stk1);
                                    }
                                    _ => (),
                                }
                            } else { () }
                        }
                    }
                },
                Task::IterT(body, l) => match l {
                    Lst::Nil => (),
                    Lst::Cons(h, t) => {
                        let s1 = stk.push_back(Value::Int(h));
                        lemma_mono(fuel - 1, fuel2 - 1, Task::Run(body), s1);
                        let d = denote(fuel - 1, Task::Run(body), s1);
                        lemma_mono(fuel - 1, fuel2 - 1, Task::IterT(body, *t), d);
                    }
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
                        Instr::Push(v) => {
                            lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), stk.push_back(v));
                        }
                        Instr::Iter(body) => {
                            if stk.len() >= 1 {
                                match stk[stk.len() - 1] {
                                    Value::LstV(l) => {
                                        let s = stk.subsequence(0, stk.len() - 1);
                                        lemma_safe_mono(fuel - 1, fuel2 - 1, Task::IterT(*body, l), s);
                                        lemma_mono(fuel - 1, fuel2 - 1, Task::IterT(*body, l), s);
                                        let stk1 = denote(fuel - 1, Task::IterT(*body, l), s);
                                        lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), stk1);
                                    }
                                    _ => (),
                                }
                            } else { () }
                        }
                    }
                },
                Task::IterT(body, l) => match l {
                    Lst::Nil => (),
                    Lst::Cons(h, t) => {
                        let s1 = stk.push_back(Value::Int(h));
                        lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(body), s1);
                        lemma_mono(fuel - 1, fuel2 - 1, Task::Run(body), s1);
                        let d = denote(fuel - 1, Task::Run(body), s1);
                        lemma_safe_mono(fuel - 1, fuel2 - 1, Task::IterT(body, *t), d);
                    }
                }
            }
        }
    }
}

// === the real work-list: a `Vec<Frame>` driver =================================

/// `Run(code)` = `NextInstr`; `IterFrame(body, lst)` = `InterpFrame::IterList` —
/// carries the remaining list; consumes the head and re-pushes itself with the tail.
pub enum Frame { Run(Box<Code>), IterFrame(Box<Code>, Lst) }

#[logic]
pub fn denote_frame(fuel: Int, f: Frame, stk: Seq<Value>) -> Seq<Value> {
    pearlite! {
        match f {
            Frame::Run(c) => denote(fuel, Task::Run(*c), stk),
            Frame::IterFrame(body, lst) => denote(fuel, Task::IterT(*body, lst), stk),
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
            Frame::IterFrame(body, lst) => safe(fuel, Task::IterT(*body, lst), stk),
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
/// `run_step`'s context). All empty-body (one `denote`/`Task` unfold each).
#[logic]
#[requires(fuel >= 1)]
#[requires(stk.len() >= 1)]
#[requires(stk[stk.len() - 1] == Value::LstV(l))]
#[ensures(denote(fuel, Task::Run(Code::Op(Instr::Iter(Box::new(body)), Box::new(rest))), stk)
          == denote(fuel - 1, Task::Run(rest),
                 denote(fuel - 1, Task::IterT(body, l), stk.subsequence(0, stk.len() - 1))))]
pub fn lemma_iter_enter(fuel: Int, body: Code, rest: Code, l: Lst, stk: Seq<Value>) {}

#[logic]
#[requires(fuel >= 1)]
#[ensures(denote(fuel, Task::IterT(body, Lst::Cons(h, Box::new(t))), stk)
          == denote(fuel - 1, Task::IterT(body, t),
                 denote(fuel - 1, Task::Run(body), stk.push_back(Value::Int(h)))))]
pub fn lemma_iter_cons(fuel: Int, body: Code, h: i64, t: Lst, stk: Seq<Value>) {}

#[logic]
#[requires(fuel >= 1)]
#[ensures(denote(fuel, Task::IterT(body, Lst::Nil), stk) == stk)]
pub fn lemma_iter_nil(fuel: Int, body: Code, stk: Seq<Value>) {}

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

/// **One work-list step** (dip_step-style extraction). Preserves both the recursive
/// denotation and the safety invariant. `false` ⇒ ill-typed (ruled out by `safe`).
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
                Instr::Iter(body) => {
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
                    let lstc = snapshot!(lst);
                    frames.push(Frame::Run(rest));
                    frames.push(Frame::IterFrame(Box::new(clone_code(&body)), lst));
                    proof_assert!(
                        lemma_iter_enter(*fuel, *bodyc, *restc, *lstc, *s0);
                        lemma_mono(*fuel - 1, *fuel, Task::IterT(*bodyc, *lstc), *s);
                        lemma_safe_mono(*fuel - 1, *fuel, Task::IterT(*bodyc, *lstc), *s);
                        lemma_mono(*fuel - 1, *fuel, Task::Run(*restc),
                                   denote(*fuel - 1, Task::IterT(*bodyc, *lstc), *s));
                        lemma_safe_mono(*fuel - 1, *fuel, Task::Run(*restc),
                                   denote(*fuel - 1, Task::IterT(*bodyc, *lstc), *s));
                        true);
                    proof_assert!(
                        lemma_frames_push(*fuel, (*below).push_back(Frame::Run(Box::new(*restc))),
                            Frame::IterFrame(Box::new(*bodyc), *lstc), *s);
                        lemma_safe_frames_push(*fuel, (*below).push_back(Frame::Run(Box::new(*restc))),
                            Frame::IterFrame(Box::new(*bodyc), *lstc), *s);
                        lemma_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)),
                            denote_frame(*fuel, Frame::IterFrame(Box::new(*bodyc), *lstc), *s));
                        lemma_safe_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)),
                            denote_frame(*fuel, Frame::IterFrame(Box::new(*bodyc), *lstc), *s));
                        lemma_frames_push(*fuel, *below, *top, *s0);
                        lemma_safe_frames_push(*fuel, *below, *top, *s0);
                        true);
                    proof_assert!(denote_frames(*fuel, frames@, stack@) == *inv);
                    proof_assert!(safe_frames(*fuel, frames@, stack@));
                    true
                }
            },
        },
        Frame::IterFrame(body, lst) => {
            let s0 = snapshot!(stack@);
            let bodyc = snapshot!(*body);
            match lst {
                Lst::Nil => {
                    proof_assert!(
                        lemma_iter_nil(*fuel, *bodyc, *s0);
                        lemma_frames_push(*fuel, *below, *top, *s0);
                        lemma_safe_frames_push(*fuel, *below, *top, *s0);
                        denote_frame(*fuel, *top, *s0) == *s0;
                        true);
                    proof_assert!(denote_frames(*fuel, frames@, stack@) == *inv);
                    proof_assert!(safe_frames(*fuel, frames@, stack@));
                    true
                }
                Lst::Cons(h, t) => {
                    let hc = h;
                    let tc = snapshot!(*t);
                    stack.push(Value::Int(h));
                    let s1 = snapshot!(stack@);
                    proof_assert!((*s1).ext_eq((*s0).push_back(Value::Int(hc))));
                    frames.push(Frame::IterFrame(Box::new(clone_code(&body)), *t));
                    let x1 = snapshot!(frames@);
                    frames.push(Frame::Run(Box::new(clone_code(&body))));
                    proof_assert!(
                        lemma_iter_cons(*fuel, *bodyc, hc, *tc, *s0);
                        lemma_mono(*fuel - 1, *fuel, Task::Run(*bodyc), *s1);
                        lemma_safe_mono(*fuel - 1, *fuel, Task::Run(*bodyc), *s1);
                        lemma_mono(*fuel - 1, *fuel, Task::IterT(*bodyc, *tc),
                                   denote(*fuel - 1, Task::Run(*bodyc), *s1));
                        lemma_safe_mono(*fuel - 1, *fuel, Task::IterT(*bodyc, *tc),
                                   denote(*fuel - 1, Task::Run(*bodyc), *s1));
                        true);
                    proof_assert!(
                        lemma_frames_push(*fuel, *x1, Frame::Run(Box::new(*bodyc)), *s1);
                        lemma_safe_frames_push(*fuel, *x1, Frame::Run(Box::new(*bodyc)), *s1);
                        lemma_frames_push(*fuel, *below, Frame::IterFrame(Box::new(*bodyc), *tc),
                            denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1));
                        lemma_safe_frames_push(*fuel, *below, Frame::IterFrame(Box::new(*bodyc), *tc),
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

/// **THE WORK-LIST THEOREM (ITER).** The real `Vec<Frame>` driver — with the
/// state-carrying `IterFrame` — computes the recursive denotation for `PUSH`+`ITER`.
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
