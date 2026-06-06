//! **Work-list `MAP` over an option — real `Vec<Frame>` driver (frame #9, `MapOptionAfter`).**
//!
//! `MAP body / (Some x) : S => (Some (body x)) : S` ; `MAP body / None : S => None : S`.
//! The `MapOptionAfter` frame is a **marker** (no data): pushed after the body runs
//! on the `Some`-payload, it re-wraps the body's result in `Some`. This is the first
//! "post-process the result" frame — the same shape as `AfterExec`/`AfterView`.
//!
//! `denote` unified over `Task = Run(Code) | WrapSome` (`WrapSome` = pop the top, push
//! `Some(top)`). Proven `run ≡ denote_frames`.

use creusot_std::prelude::*;

pub enum Value { Int(i64), Bool(bool), None_, Some_(Box<Value>) }
pub enum Instr { Push(Value), MapOpt(Box<Code>) }
pub enum Code { Halt, Op(Instr, Box<Code>) }

/// Run a `Code`, or `WrapSome` (the `MapOptionAfter` post-step: wrap the top in `Some`).
pub enum Task { Run(Code), WrapSome }

#[logic]
#[variant(fuel)]
pub fn denote(fuel: Int, task: Task, stk: Seq<Value>) -> Seq<Value> {
    pearlite! {
        if fuel <= 0 { stk }
        else {
            match task {
                Task::WrapSome => {
                    if stk.len() >= 1 {
                        stk.subsequence(0, stk.len() - 1).push_back(Value::Some_(Box::new(stk[stk.len() - 1])))
                    } else { stk }
                }
                Task::Run(code) => match code {
                    Code::Halt => stk,
                    Code::Op(instr, rest) => {
                        let stk1 = match instr {
                            Instr::Push(v) => stk.push_back(v),
                            Instr::MapOpt(body) => {
                                if stk.len() >= 1 {
                                    let s = stk.subsequence(0, stk.len() - 1);
                                    match stk[stk.len() - 1] {
                                        Value::None_ => s.push_back(Value::None_),
                                        Value::Some_(x) =>
                                            denote(fuel - 1, Task::WrapSome,
                                                   denote(fuel - 1, Task::Run(*body), s.push_back(*x))),
                                        _ => stk,
                                    }
                                } else { stk }
                            }
                        };
                        denote(fuel - 1, Task::Run(*rest), stk1)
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
                Task::WrapSome => stk.len() >= 1,
                Task::Run(code) => match code {
                    Code::Halt => true,
                    Code::Op(instr, rest) => match instr {
                        Instr::Push(v) => safe(fuel - 1, Task::Run(*rest), stk.push_back(v)),
                        Instr::MapOpt(body) =>
                            stk.len() >= 1
                            && {
                                let s = stk.subsequence(0, stk.len() - 1);
                                match stk[stk.len() - 1] {
                                    Value::None_ => safe(fuel - 1, Task::Run(*rest), s.push_back(Value::None_)),
                                    Value::Some_(x) => {
                                        let s1 = s.push_back(*x);
                                        safe(fuel - 1, Task::Run(*body), s1)
                                        && safe(fuel - 1, Task::WrapSome, denote(fuel - 1, Task::Run(*body), s1))
                                        && safe(fuel - 1, Task::Run(*rest),
                                                denote(fuel - 1, Task::WrapSome, denote(fuel - 1, Task::Run(*body), s1)))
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
                Task::WrapSome => (),   // non-recursive; both fuels > 0 give the same wrap
                Task::Run(code) => match code {
                    Code::Halt => (),
                    Code::Op(instr, rest) => match instr {
                        Instr::Push(v) => { lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), stk.push_back(v)); }
                        Instr::MapOpt(body) => {
                            if stk.len() >= 1 {
                                let s = stk.subsequence(0, stk.len() - 1);
                                match stk[stk.len() - 1] {
                                    Value::None_ => { lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), s.push_back(Value::None_)); }
                                    Value::Some_(x) => {
                                        let s1 = s.push_back(*x);
                                        lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*body), s1);
                                        let d = denote(fuel - 1, Task::Run(*body), s1);
                                        lemma_mono(fuel - 1, fuel2 - 1, Task::WrapSome, d);
                                        let stk1 = denote(fuel - 1, Task::WrapSome, d);
                                        lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), stk1);
                                    }
                                    _ => (),
                                }
                            } else { () }
                        }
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
                Task::WrapSome => (),
                Task::Run(code) => match code {
                    Code::Halt => (),
                    Code::Op(instr, rest) => match instr {
                        Instr::Push(v) => { lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), stk.push_back(v)); }
                        Instr::MapOpt(body) => {
                            if stk.len() >= 1 {
                                let s = stk.subsequence(0, stk.len() - 1);
                                match stk[stk.len() - 1] {
                                    Value::None_ => { lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), s.push_back(Value::None_)); }
                                    Value::Some_(x) => {
                                        let s1 = s.push_back(*x);
                                        lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(*body), s1);
                                        lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*body), s1);
                                        let d = denote(fuel - 1, Task::Run(*body), s1);
                                        lemma_safe_mono(fuel - 1, fuel2 - 1, Task::WrapSome, d);
                                        lemma_mono(fuel - 1, fuel2 - 1, Task::WrapSome, d);
                                        let stk1 = denote(fuel - 1, Task::WrapSome, d);
                                        lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), stk1);
                                    }
                                    _ => (),
                                }
                            } else { () }
                        }
                    }
                }
            }
        }
    }
}

// === the real work-list ========================================================

/// `Run(code)` = `NextInstr`; `WrapFrame` = `InterpFrame::MapOptionAfter` (wrap top in `Some`).
pub enum Frame { Run(Box<Code>), WrapFrame }

#[logic]
pub fn denote_frame(fuel: Int, f: Frame, stk: Seq<Value>) -> Seq<Value> {
    pearlite! { match f {
        Frame::Run(c) => denote(fuel, Task::Run(*c), stk),
        Frame::WrapFrame => denote(fuel, Task::WrapSome, stk),
    } }
}

#[logic]
#[variant(frames.len())]
pub fn denote_frames(fuel: Int, frames: Seq<Frame>, stk: Seq<Value>) -> Seq<Value> {
    pearlite! {
        if frames.len() == 0 { stk }
        else { denote_frames(fuel, frames.subsequence(0, frames.len() - 1),
                             denote_frame(fuel, frames[frames.len() - 1], stk)) }
    }
}

#[logic]
pub fn safe_frame(fuel: Int, f: Frame, stk: Seq<Value>) -> bool {
    pearlite! { match f {
        Frame::Run(c) => safe(fuel, Task::Run(*c), stk),
        Frame::WrapFrame => safe(fuel, Task::WrapSome, stk),
    } }
}

#[logic]
#[variant(frames.len())]
pub fn safe_frames(fuel: Int, frames: Seq<Frame>, stk: Seq<Value>) -> bool {
    pearlite! {
        if frames.len() == 0 { true }
        else { safe_frame(fuel, frames[frames.len() - 1], stk)
              && safe_frames(fuel, frames.subsequence(0, frames.len() - 1),
                             denote_frame(fuel, frames[frames.len() - 1], stk)) }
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
          == (safe_frame(fuel, f, stk) && safe_frames(fuel, frames, denote_frame(fuel, f, stk))))]
pub fn lemma_safe_frames_push(fuel: Int, frames: Seq<Frame>, f: Frame, stk: Seq<Value>) {
    pearlite! {
        let pushed = frames.push_back(f);
        proof_assert!(pushed.len() == frames.len() + 1);
        proof_assert!(pushed[pushed.len() - 1] == f);
        proof_assert!(pushed.subsequence(0, pushed.len() - 1).ext_eq(frames));
    }
}

/// One-step unfolds.
#[logic]
#[requires(fuel >= 1)]
#[requires(stk.len() >= 1)]
#[requires(stk[stk.len() - 1] == Value::Some_(Box::new(x)))]
#[ensures(denote(fuel, Task::Run(Code::Op(Instr::MapOpt(Box::new(body)), Box::new(rest))), stk)
          == denote(fuel - 1, Task::Run(rest),
                 denote(fuel - 1, Task::WrapSome,
                     denote(fuel - 1, Task::Run(body), stk.subsequence(0, stk.len() - 1).push_back(x)))))]
pub fn lemma_some(fuel: Int, body: Code, rest: Code, x: Value, stk: Seq<Value>) {}
#[logic]
#[requires(fuel >= 1)]
#[requires(stk.len() >= 1)]
#[requires(stk[stk.len() - 1] == Value::None_)]
#[ensures(denote(fuel, Task::Run(Code::Op(Instr::MapOpt(Box::new(body)), Box::new(rest))), stk)
          == denote(fuel - 1, Task::Run(rest), stk.subsequence(0, stk.len() - 1).push_back(Value::None_)))]
pub fn lemma_none(fuel: Int, body: Code, rest: Code, stk: Seq<Value>) {}
#[logic]
#[requires(fuel >= 1)]
#[requires(stk.len() >= 1)]
#[ensures(denote(fuel, Task::WrapSome, stk)
          == stk.subsequence(0, stk.len() - 1).push_back(Value::Some_(Box::new(stk[stk.len() - 1]))))]
pub fn lemma_wrap(fuel: Int, stk: Seq<Value>) {}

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
    match c { Code::Halt => Code::Halt, Code::Op(i, k) => Code::Op(clone_instr(i), Box::new(clone_code(k))) }
}
#[trusted]
#[ensures(result == *i)]
fn clone_instr(i: &Instr) -> Instr {
    match i { Instr::Push(v) => Instr::Push(clone_value(v)), Instr::MapOpt(b) => Instr::MapOpt(Box::new(clone_code(b))) }
}
#[trusted]
#[ensures(result == *v)]
fn clone_value(v: &Value) -> Value {
    match v {
        Value::Int(n) => Value::Int(*n), Value::Bool(b) => Value::Bool(*b),
        Value::None_ => Value::None_, Value::Some_(x) => Value::Some_(Box::new(clone_value(x))),
    }
}

/// **One work-list step**.
#[requires(frames@.len() >= 1)]
#[requires(safe_frames(*fuel, frames@, stack@))]
#[requires(*fuel >= 1)]
#[ensures(result ==> denote_frames(*fuel, (^frames)@, (^stack)@) == denote_frames(*fuel, frames@, stack@))]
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
        Frame::WrapFrame => {
            let s0 = snapshot!(stack@);
            let r = stack.pop();
            stack.push(Value::Some_(Box::new(r)));
            let s2 = snapshot!(stack@);
            proof_assert!((*s2).ext_eq((*s0).subsequence(0, (*s0).len() - 1).push_back(Value::Some_(Box::new((*s0)[(*s0).len() - 1])))));
            proof_assert!(
                lemma_wrap(*fuel, *s0);
                lemma_frames_push(*fuel, *below, *top, *s0);
                lemma_safe_frames_push(*fuel, *below, *top, *s0);
                denote_frame(*fuel, *top, *s0) == *s2;
                true);
            proof_assert!(denote_frames(*fuel, frames@, stack@) == *inv);
            proof_assert!(safe_frames(*fuel, frames@, stack@));
            true
        }
        Frame::Run(code) => match *code {
            Code::Halt => {
                proof_assert!(lemma_frames_push(*fuel, *below, *top, stack@); true);
                proof_assert!(lemma_safe_frames_push(*fuel, *below, *top, stack@); true);
                proof_assert!(denote_frames(*fuel, frames@, stack@) == *inv);
                proof_assert!(safe_frames(*fuel, frames@, stack@));
                true
            }
            Code::Op(instr, rest) => {
                let restc = snapshot!(*rest);
                let s0 = snapshot!(stack@);
                match instr {
                    Instr::Push(v) => {
                        let vc = snapshot!(v);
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
                    Instr::MapOpt(body) => {
                        let bodyc = snapshot!(*body);
                        let o = stack.pop();
                        let s = snapshot!(stack@);
                        proof_assert!((*s).ext_eq((*s0).subsequence(0, (*s0).len() - 1)));
                        proof_assert!(o == (*s0)[(*s0).len() - 1]);
                        match o {
                            Value::None_ => {
                                stack.push(Value::None_);
                                frames.push(Frame::Run(rest));
                                let s2 = snapshot!(stack@);
                                proof_assert!((*s2).ext_eq((*s).push_back(Value::None_)));
                                proof_assert!(
                                    lemma_none(*fuel, *bodyc, *restc, *s0);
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
                            Value::Some_(x) => {
                                let xc = snapshot!(*x);
                                stack.push(*x);
                                let s1 = snapshot!(stack@);
                                proof_assert!((*s1).ext_eq((*s).push_back(*xc)));
                                frames.push(Frame::Run(rest));
                                frames.push(Frame::WrapFrame);
                                let x1 = snapshot!(frames@);
                                frames.push(Frame::Run(Box::new(clone_code(&body))));
                                proof_assert!(
                                    lemma_some(*fuel, *bodyc, *restc, *xc, *s0);
                                    lemma_mono(*fuel - 1, *fuel, Task::Run(*bodyc), *s1);
                                    lemma_safe_mono(*fuel - 1, *fuel, Task::Run(*bodyc), *s1);
                                    lemma_mono(*fuel - 1, *fuel, Task::WrapSome, denote(*fuel - 1, Task::Run(*bodyc), *s1));
                                    lemma_safe_mono(*fuel - 1, *fuel, Task::WrapSome, denote(*fuel - 1, Task::Run(*bodyc), *s1));
                                    lemma_mono(*fuel - 1, *fuel, Task::Run(*restc),
                                               denote(*fuel - 1, Task::WrapSome, denote(*fuel - 1, Task::Run(*bodyc), *s1)));
                                    lemma_safe_mono(*fuel - 1, *fuel, Task::Run(*restc),
                                               denote(*fuel - 1, Task::WrapSome, denote(*fuel - 1, Task::Run(*bodyc), *s1)));
                                    true);
                                proof_assert!(
                                    lemma_frames_push(*fuel, *x1, Frame::Run(Box::new(*bodyc)), *s1);
                                    lemma_safe_frames_push(*fuel, *x1, Frame::Run(Box::new(*bodyc)), *s1);
                                    lemma_frames_push(*fuel, (*below).push_back(Frame::Run(Box::new(*restc))),
                                        Frame::WrapFrame, denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1));
                                    lemma_safe_frames_push(*fuel, (*below).push_back(Frame::Run(Box::new(*restc))),
                                        Frame::WrapFrame, denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1));
                                    lemma_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)),
                                        denote_frame(*fuel, Frame::WrapFrame,
                                            denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1)));
                                    lemma_safe_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)),
                                        denote_frame(*fuel, Frame::WrapFrame,
                                            denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1)));
                                    lemma_frames_push(*fuel, *below, *top, *s0);
                                    lemma_safe_frames_push(*fuel, *below, *top, *s0);
                                    true);
                                proof_assert!(denote_frames(*fuel, frames@, stack@) == *inv);
                                proof_assert!(safe_frames(*fuel, frames@, stack@));
                            }
                            _ => return false,
                        }
                        true
                    }
                }
            }
        }
    }
}

/// **THE WORK-LIST THEOREM (MAP over option).**
#[variant(n)]
#[requires(safe_frames(*fuel, frames@, stack@))]
#[requires(*fuel >= 1)]
#[ensures(result ==> (^stack)@ == denote_frames(*fuel, frames@, stack@) && (^frames)@.len() == 0)]
pub fn run(n: usize, fuel: Snapshot<Int>, frames: &mut Vec<Frame>, stack: &mut Stack) -> bool {
    if frames.len() == 0 {
        proof_assert!(denote_frames(*fuel, frames@, stack@) == stack@);
        return true;
    }
    if n == 0 { return false; }
    let inv = snapshot!(denote_frames(*fuel, frames@, stack@));
    if !run_step(fuel, frames, stack) { return false; }
    proof_assert!(denote_frames(*fuel, frames@, stack@) == *inv);
    run(n - 1, fuel, frames, stack)
}
