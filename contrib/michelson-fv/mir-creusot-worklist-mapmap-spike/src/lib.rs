//! **Work-list `MAP` over a map — real `Vec<Frame>` driver (frame #10, `MapMapAccum`).**
//!
//! Like `MapListAccum`, but over a map: the body receives a `(key, value)` pair and
//! produces a new value; the result map keeps the keys with the new values. The frame
//! carries the remaining `(k,v)` pairs, the output accumulator, AND a **`current_key`**
//! — the key whose value the body is currently computing, remembered until the result
//! comes back. That `current_key` is the only genuinely-new state vs `MapListAccum`.
//!
//! `denote` over `Task = Run(Code) | MapMapT(Code, PLst remaining, PLst acc, i64 ck)`.
//! Map / accumulator modelled as a cons-list of `(k,v)` pairs. Proven `run ≡ denote_frames`.

use creusot_std::prelude::*;

pub enum PLst { Nil, Cons(i64, i64, Box<PLst>) }
pub enum Value { Int(i64), Bool(bool), Pair(i64, i64), MapV(PLst) }
pub enum Instr { Push(Value), MapMap(Box<Code>) }
pub enum Code { Halt, Op(Instr, Box<Code>) }

/// `MapMapT(body, remaining, acc, ck)`: collect the top result as the value for key
/// `ck`, append `(ck, result)` to `acc`, then map `body` over the remaining `(k,v)`.
pub enum Task { Run(Code), MapMapT(Code, PLst, PLst, i64) }

#[logic]
pub fn as_int(v: Value) -> i64 { pearlite! { match v { Value::Int(n) => n, _ => 0i64 } } }
#[logic]
pub fn is_int(v: Value) -> bool { pearlite! { match v { Value::Int(_) => true, _ => false } } }

/// Append `(k, r)` at the end of a pair-list (the map accumulator).
#[logic]
pub fn psnoc(p: PLst, k: i64, r: i64) -> PLst {
    pearlite! {
        match p {
            PLst::Nil => PLst::Cons(k, r, Box::new(PLst::Nil)),
            PLst::Cons(k0, v0, t) => PLst::Cons(k0, v0, Box::new(psnoc(*t, k, r))),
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
                            Instr::MapMap(body) => {
                                if stk.len() >= 1 {
                                    match stk[stk.len() - 1] {
                                        Value::MapV(pl) => {
                                            let s = stk.subsequence(0, stk.len() - 1);
                                            match pl {
                                                PLst::Nil => s.push_back(Value::MapV(PLst::Nil)),
                                                PLst::Cons(k, v, restp) =>
                                                    denote(fuel - 1, Task::MapMapT(*body, *restp, PLst::Nil, k),
                                                           denote(fuel - 1, Task::Run(*body), s.push_back(Value::Pair(k, v)))),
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
                // entered with the body result (the new value for key `ck`) on top.
                Task::MapMapT(body, remaining, acc, ck) => {
                    if stk.len() >= 1 {
                        let r = as_int(stk[stk.len() - 1]);
                        let s = stk.subsequence(0, stk.len() - 1);
                        let acc2 = psnoc(acc, ck, r);
                        match remaining {
                            PLst::Nil => s.push_back(Value::MapV(acc2)),
                            PLst::Cons(k2, v2, rest) =>
                                denote(fuel - 1, Task::MapMapT(body, *rest, acc2, k2),
                                       denote(fuel - 1, Task::Run(body), s.push_back(Value::Pair(k2, v2)))),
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
                        Instr::MapMap(body) =>
                            stk.len() >= 1
                            && match stk[stk.len() - 1] {
                                Value::MapV(pl) => {
                                    let s = stk.subsequence(0, stk.len() - 1);
                                    match pl {
                                        PLst::Nil => safe(fuel - 1, Task::Run(*rest), s.push_back(Value::MapV(PLst::Nil))),
                                        PLst::Cons(k, v, restp) => {
                                            let s1 = s.push_back(Value::Pair(k, v));
                                            safe(fuel - 1, Task::Run(*body), s1)
                                            && safe(fuel - 1, Task::MapMapT(*body, *restp, PLst::Nil, k),
                                                    denote(fuel - 1, Task::Run(*body), s1))
                                            && safe(fuel - 1, Task::Run(*rest),
                                                    denote(fuel - 1, Task::MapMapT(*body, *restp, PLst::Nil, k),
                                                           denote(fuel - 1, Task::Run(*body), s1)))
                                        }
                                    }
                                }
                                _ => false,
                            },
                    }
                },
                Task::MapMapT(body, remaining, acc, ck) =>
                    stk.len() >= 1
                    && is_int(stk[stk.len() - 1])
                    && {
                        let s = stk.subsequence(0, stk.len() - 1);
                        let acc2 = psnoc(acc, ck, as_int(stk[stk.len() - 1]));
                        match remaining {
                            PLst::Nil => true,
                            PLst::Cons(k2, v2, rest) => {
                                let s1 = s.push_back(Value::Pair(k2, v2));
                                safe(fuel - 1, Task::Run(body), s1)
                                && safe(fuel - 1, Task::MapMapT(body, *rest, acc2, k2),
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
                        Instr::MapMap(body) => {
                            if stk.len() >= 1 {
                                match stk[stk.len() - 1] {
                                    Value::MapV(pl) => {
                                        let s = stk.subsequence(0, stk.len() - 1);
                                        match pl {
                                            PLst::Nil => { lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), s.push_back(Value::MapV(PLst::Nil))); }
                                            PLst::Cons(k, v, restp) => {
                                                let s1 = s.push_back(Value::Pair(k, v));
                                                lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*body), s1);
                                                let d = denote(fuel - 1, Task::Run(*body), s1);
                                                lemma_mono(fuel - 1, fuel2 - 1, Task::MapMapT(*body, *restp, PLst::Nil, k), d);
                                                let stk1 = denote(fuel - 1, Task::MapMapT(*body, *restp, PLst::Nil, k), d);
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
                Task::MapMapT(body, remaining, acc, ck) => {
                    if stk.len() >= 1 {
                        let s = stk.subsequence(0, stk.len() - 1);
                        let acc2 = psnoc(acc, ck, as_int(stk[stk.len() - 1]));
                        match remaining {
                            PLst::Nil => (),
                            PLst::Cons(k2, v2, rest) => {
                                let s1 = s.push_back(Value::Pair(k2, v2));
                                lemma_mono(fuel - 1, fuel2 - 1, Task::Run(body), s1);
                                let d = denote(fuel - 1, Task::Run(body), s1);
                                lemma_mono(fuel - 1, fuel2 - 1, Task::MapMapT(body, *rest, acc2, k2), d);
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
                        Instr::MapMap(body) => {
                            if stk.len() >= 1 {
                                match stk[stk.len() - 1] {
                                    Value::MapV(pl) => {
                                        let s = stk.subsequence(0, stk.len() - 1);
                                        match pl {
                                            PLst::Nil => { lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), s.push_back(Value::MapV(PLst::Nil))); }
                                            PLst::Cons(k, v, restp) => {
                                                let s1 = s.push_back(Value::Pair(k, v));
                                                lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(*body), s1);
                                                lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*body), s1);
                                                let d = denote(fuel - 1, Task::Run(*body), s1);
                                                lemma_safe_mono(fuel - 1, fuel2 - 1, Task::MapMapT(*body, *restp, PLst::Nil, k), d);
                                                lemma_mono(fuel - 1, fuel2 - 1, Task::MapMapT(*body, *restp, PLst::Nil, k), d);
                                                let stk1 = denote(fuel - 1, Task::MapMapT(*body, *restp, PLst::Nil, k), d);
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
                Task::MapMapT(body, remaining, acc, ck) => {
                    if stk.len() >= 1 {
                        let s = stk.subsequence(0, stk.len() - 1);
                        let acc2 = psnoc(acc, ck, as_int(stk[stk.len() - 1]));
                        match remaining {
                            PLst::Nil => (),
                            PLst::Cons(k2, v2, rest) => {
                                let s1 = s.push_back(Value::Pair(k2, v2));
                                lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(body), s1);
                                lemma_mono(fuel - 1, fuel2 - 1, Task::Run(body), s1);
                                let d = denote(fuel - 1, Task::Run(body), s1);
                                lemma_safe_mono(fuel - 1, fuel2 - 1, Task::MapMapT(body, *rest, acc2, k2), d);
                            }
                        }
                    } else { () }
                }
            }
        }
    }
}

// === the real work-list ========================================================

/// `Run` = `NextInstr`; `MapMapFrame(body, remaining, acc, ck)` = `InterpFrame::MapMapAccum`.
pub enum Frame { Run(Box<Code>), MapMapFrame(Box<Code>, PLst, PLst, i64) }

#[logic]
pub fn denote_frame(fuel: Int, f: Frame, stk: Seq<Value>) -> Seq<Value> {
    pearlite! { match f {
        Frame::Run(c) => denote(fuel, Task::Run(*c), stk),
        Frame::MapMapFrame(body, rem, acc, ck) => denote(fuel, Task::MapMapT(*body, rem, acc, ck), stk),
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
        Frame::MapMapFrame(body, rem, acc, ck) => safe(fuel, Task::MapMapT(*body, rem, acc, ck), stk),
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
#[requires(stk[stk.len() - 1] == Value::MapV(PLst::Cons(k, v, Box::new(restp))))]
#[ensures(denote(fuel, Task::Run(Code::Op(Instr::MapMap(Box::new(body)), Box::new(rest))), stk)
          == denote(fuel - 1, Task::Run(rest),
                 denote(fuel - 1, Task::MapMapT(body, restp, PLst::Nil, k),
                     denote(fuel - 1, Task::Run(body), stk.subsequence(0, stk.len() - 1).push_back(Value::Pair(k, v))))))]
pub fn lemma_enter_cons(fuel: Int, body: Code, rest: Code, k: i64, v: i64, restp: PLst, stk: Seq<Value>) {}
#[logic]
#[requires(fuel >= 1)]
#[requires(stk.len() >= 1)]
#[requires(stk[stk.len() - 1] == Value::MapV(PLst::Nil))]
#[ensures(denote(fuel, Task::Run(Code::Op(Instr::MapMap(Box::new(body)), Box::new(rest))), stk)
          == denote(fuel - 1, Task::Run(rest), stk.subsequence(0, stk.len() - 1).push_back(Value::MapV(PLst::Nil))))]
pub fn lemma_enter_nil(fuel: Int, body: Code, rest: Code, stk: Seq<Value>) {}
#[logic]
#[requires(fuel >= 1)]
#[requires(stk.len() >= 1)]
#[requires(is_int(stk[stk.len() - 1]))]
#[ensures(denote(fuel, Task::MapMapT(body, PLst::Cons(k2, v2, Box::new(rest)), acc, ck), stk)
          == denote(fuel - 1, Task::MapMapT(body, rest, psnoc(acc, ck, as_int(stk[stk.len() - 1])), k2),
                 denote(fuel - 1, Task::Run(body), stk.subsequence(0, stk.len() - 1).push_back(Value::Pair(k2, v2)))))]
pub fn lemma_t_cons(fuel: Int, body: Code, k2: i64, v2: i64, rest: PLst, acc: PLst, ck: i64, stk: Seq<Value>) {}
#[logic]
#[requires(fuel >= 1)]
#[requires(stk.len() >= 1)]
#[requires(is_int(stk[stk.len() - 1]))]
#[ensures(denote(fuel, Task::MapMapT(body, PLst::Nil, acc, ck), stk)
          == stk.subsequence(0, stk.len() - 1).push_back(Value::MapV(psnoc(acc, ck, as_int(stk[stk.len() - 1])))))]
pub fn lemma_t_nil(fuel: Int, body: Code, acc: PLst, ck: i64, stk: Seq<Value>) {}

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
    match i { Instr::Push(v) => Instr::Push(clone_value(v)), Instr::MapMap(b) => Instr::MapMap(Box::new(clone_code(b))) }
}
#[trusted]
#[ensures(result == *v)]
fn clone_value(v: &Value) -> Value {
    match v {
        Value::Int(n) => Value::Int(*n), Value::Bool(b) => Value::Bool(*b),
        Value::Pair(a, b) => Value::Pair(*a, *b), Value::MapV(l) => Value::MapV(clone_plst(l)),
    }
}
#[trusted]
#[ensures(result == *l)]
fn clone_plst(l: &PLst) -> PLst {
    match l { PLst::Nil => PLst::Nil, PLst::Cons(k, v, t) => PLst::Cons(*k, *v, Box::new(clone_plst(t))) }
}

/// `psnoc` proven (mirrors the logic).
#[ensures(result == psnoc(p, k, r))]
fn plst_snoc(p: PLst, k: i64, r: i64) -> PLst {
    match p {
        PLst::Nil => PLst::Cons(k, r, Box::new(PLst::Nil)),
        PLst::Cons(k0, v0, t) => PLst::Cons(k0, v0, Box::new(plst_snoc(*t, k, r))),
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
                    Instr::MapMap(body) => {
                        let bodyc = snapshot!(*body);
                        let pl = match stack.pop() { Value::MapV(p) => p, _ => return false };
                        let s = snapshot!(stack@);
                        proof_assert!((*s).ext_eq((*s0).subsequence(0, (*s0).len() - 1)));
                        proof_assert!((*s0)[(*s0).len() - 1] == Value::MapV(pl));
                        match pl {
                            PLst::Nil => {
                                stack.push(Value::MapV(PLst::Nil));
                                frames.push(Frame::Run(rest));
                                let s2 = snapshot!(stack@);
                                proof_assert!((*s2).ext_eq((*s).push_back(Value::MapV(PLst::Nil))));
                                proof_assert!(
                                    lemma_enter_nil(*fuel, *bodyc, *restc, *s0);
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
                            PLst::Cons(k, v, restp) => {
                                let kc = k; let vc = v;
                                let restpc = snapshot!(*restp);
                                stack.push(Value::Pair(k, v));
                                let s1 = snapshot!(stack@);
                                proof_assert!((*s1).ext_eq((*s).push_back(Value::Pair(kc, vc))));
                                frames.push(Frame::Run(rest));
                                frames.push(Frame::MapMapFrame(Box::new(clone_code(&body)), *restp, PLst::Nil, k));
                                let x1 = snapshot!(frames@);
                                frames.push(Frame::Run(Box::new(clone_code(&body))));
                                proof_assert!(
                                    lemma_enter_cons(*fuel, *bodyc, *restc, kc, vc, *restpc, *s0);
                                    lemma_mono(*fuel - 1, *fuel, Task::Run(*bodyc), *s1);
                                    lemma_safe_mono(*fuel - 1, *fuel, Task::Run(*bodyc), *s1);
                                    lemma_mono(*fuel - 1, *fuel, Task::MapMapT(*bodyc, *restpc, PLst::Nil, kc),
                                               denote(*fuel - 1, Task::Run(*bodyc), *s1));
                                    lemma_safe_mono(*fuel - 1, *fuel, Task::MapMapT(*bodyc, *restpc, PLst::Nil, kc),
                                               denote(*fuel - 1, Task::Run(*bodyc), *s1));
                                    lemma_mono(*fuel - 1, *fuel, Task::Run(*restc),
                                               denote(*fuel - 1, Task::MapMapT(*bodyc, *restpc, PLst::Nil, kc),
                                                   denote(*fuel - 1, Task::Run(*bodyc), *s1)));
                                    lemma_safe_mono(*fuel - 1, *fuel, Task::Run(*restc),
                                               denote(*fuel - 1, Task::MapMapT(*bodyc, *restpc, PLst::Nil, kc),
                                                   denote(*fuel - 1, Task::Run(*bodyc), *s1)));
                                    true);
                                proof_assert!(
                                    lemma_frames_push(*fuel, *x1, Frame::Run(Box::new(*bodyc)), *s1);
                                    lemma_safe_frames_push(*fuel, *x1, Frame::Run(Box::new(*bodyc)), *s1);
                                    lemma_frames_push(*fuel, (*below).push_back(Frame::Run(Box::new(*restc))),
                                        Frame::MapMapFrame(Box::new(*bodyc), *restpc, PLst::Nil, kc),
                                        denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1));
                                    lemma_safe_frames_push(*fuel, (*below).push_back(Frame::Run(Box::new(*restc))),
                                        Frame::MapMapFrame(Box::new(*bodyc), *restpc, PLst::Nil, kc),
                                        denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1));
                                    lemma_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)),
                                        denote_frame(*fuel, Frame::MapMapFrame(Box::new(*bodyc), *restpc, PLst::Nil, kc),
                                            denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1)));
                                    lemma_safe_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)),
                                        denote_frame(*fuel, Frame::MapMapFrame(Box::new(*bodyc), *restpc, PLst::Nil, kc),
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
                }
            }
        },
        Frame::MapMapFrame(body, remaining, acc, ck) => {
            let s0 = snapshot!(stack@);
            let bodyc = snapshot!(*body);
            let accc = snapshot!(acc);
            let ckc = ck;
            let r = match stack.pop() { Value::Int(rv) => rv, _ => return false };
            let s = snapshot!(stack@);
            proof_assert!((*s).ext_eq((*s0).subsequence(0, (*s0).len() - 1)));
            proof_assert!((*s0)[(*s0).len() - 1] == Value::Int(r) && as_int((*s0)[(*s0).len() - 1]) == r);
            let acc2 = plst_snoc(acc, ck, r);
            let acc2c = snapshot!(psnoc(*accc, ckc, r));
            match remaining {
                PLst::Nil => {
                    stack.push(Value::MapV(acc2));
                    let s2 = snapshot!(stack@);
                    proof_assert!((*s2).ext_eq((*s).push_back(Value::MapV(*acc2c))));
                    proof_assert!(
                        lemma_t_nil(*fuel, *bodyc, *accc, ckc, *s0);
                        lemma_frames_push(*fuel, *below, *top, *s0);
                        lemma_safe_frames_push(*fuel, *below, *top, *s0);
                        denote_frame(*fuel, *top, *s0) == *s2;
                        true);
                    proof_assert!(denote_frames(*fuel, frames@, stack@) == *inv);
                    proof_assert!(safe_frames(*fuel, frames@, stack@));
                    true
                }
                PLst::Cons(k2, v2, rest) => {
                    let k2c = k2; let v2c = v2;
                    let restc2 = snapshot!(*rest);
                    stack.push(Value::Pair(k2, v2));
                    let s1 = snapshot!(stack@);
                    proof_assert!((*s1).ext_eq((*s).push_back(Value::Pair(k2c, v2c))));
                    frames.push(Frame::MapMapFrame(Box::new(clone_code(&body)), *rest, acc2, k2));
                    let x1 = snapshot!(frames@);
                    frames.push(Frame::Run(Box::new(clone_code(&body))));
                    proof_assert!(
                        lemma_t_cons(*fuel, *bodyc, k2c, v2c, *restc2, *accc, ckc, *s0);
                        lemma_mono(*fuel - 1, *fuel, Task::Run(*bodyc), *s1);
                        lemma_safe_mono(*fuel - 1, *fuel, Task::Run(*bodyc), *s1);
                        lemma_mono(*fuel - 1, *fuel, Task::MapMapT(*bodyc, *restc2, *acc2c, k2c),
                                   denote(*fuel - 1, Task::Run(*bodyc), *s1));
                        lemma_safe_mono(*fuel - 1, *fuel, Task::MapMapT(*bodyc, *restc2, *acc2c, k2c),
                                   denote(*fuel - 1, Task::Run(*bodyc), *s1));
                        true);
                    proof_assert!(
                        lemma_frames_push(*fuel, *x1, Frame::Run(Box::new(*bodyc)), *s1);
                        lemma_safe_frames_push(*fuel, *x1, Frame::Run(Box::new(*bodyc)), *s1);
                        lemma_frames_push(*fuel, *below, Frame::MapMapFrame(Box::new(*bodyc), *restc2, *acc2c, k2c),
                            denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1));
                        lemma_safe_frames_push(*fuel, *below, Frame::MapMapFrame(Box::new(*bodyc), *restc2, *acc2c, k2c),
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

/// **THE WORK-LIST THEOREM (MAP over map).**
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
