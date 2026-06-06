//! **Work-list `ITER` over list / set / map — real `Vec<Frame>` driver
//! (frames #5 `IterList`, #6 `IterSet`, #7 `IterMap`).**
//!
//! These three production frames differ ONLY in the source collection type (their
//! `remaining` field is `vec`/`btree_set`/`btree_map::IntoIter`); the driver logic is
//! identical. We prove that once, by making the iteration frame **collection-agnostic**:
//! the `IterFrame` carries a list of *element Values* (`VLst`), and three entry
//! instructions (`IterL`/`IterS`/`IterM`) feed it from a `LstV`/`SetV`/`MapV`.
//! List/set elements are `Int`s, map elements are `Pair`s — but the mechanism (push
//! element, run body, re-push the frame with the tail) is one and the same. The three
//! entry arms below are deliberately near-identical (modulo the matched constructor):
//! that *is* the "mechanical fill-in". Proven `run ≡ denote_frames`.

use creusot_std::prelude::*;

pub enum Value { Int(i64), Bool(bool), Pair(i64, i64), LstV(VLst), SetV(VLst), MapV(VLst) }
pub enum VLst { Nil, Cons(Box<Value>, Box<VLst>) }

pub enum Instr { Push(Value), IterL(Box<Code>), IterS(Box<Code>), IterM(Box<Code>) }
pub enum Code { Halt, Op(Instr, Box<Code>) }

pub enum Task { Run(Code), IterT(Code, VLst) }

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
                            Instr::IterL(body) => if stk.len() >= 1 { match stk[stk.len() - 1] {
                                Value::LstV(vl) => denote(fuel - 1, Task::IterT(*body, vl), stk.subsequence(0, stk.len() - 1)),
                                _ => stk } } else { stk },
                            Instr::IterS(body) => if stk.len() >= 1 { match stk[stk.len() - 1] {
                                Value::SetV(vl) => denote(fuel - 1, Task::IterT(*body, vl), stk.subsequence(0, stk.len() - 1)),
                                _ => stk } } else { stk },
                            Instr::IterM(body) => if stk.len() >= 1 { match stk[stk.len() - 1] {
                                Value::MapV(vl) => denote(fuel - 1, Task::IterT(*body, vl), stk.subsequence(0, stk.len() - 1)),
                                _ => stk } } else { stk },
                        };
                        denote(fuel - 1, Task::Run(*rest), stk1)
                    }
                },
                Task::IterT(body, l) => match l {
                    VLst::Nil => stk,
                    VLst::Cons(v, t) =>
                        denote(fuel - 1, Task::IterT(body, *t),
                               denote(fuel - 1, Task::Run(body), stk.push_back(*v))),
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
                        Instr::IterL(body) => stk.len() >= 1 && match stk[stk.len() - 1] {
                            Value::LstV(vl) => { let s = stk.subsequence(0, stk.len() - 1);
                                safe(fuel - 1, Task::IterT(*body, vl), s)
                                && safe(fuel - 1, Task::Run(*rest), denote(fuel - 1, Task::IterT(*body, vl), s)) }
                            _ => false },
                        Instr::IterS(body) => stk.len() >= 1 && match stk[stk.len() - 1] {
                            Value::SetV(vl) => { let s = stk.subsequence(0, stk.len() - 1);
                                safe(fuel - 1, Task::IterT(*body, vl), s)
                                && safe(fuel - 1, Task::Run(*rest), denote(fuel - 1, Task::IterT(*body, vl), s)) }
                            _ => false },
                        Instr::IterM(body) => stk.len() >= 1 && match stk[stk.len() - 1] {
                            Value::MapV(vl) => { let s = stk.subsequence(0, stk.len() - 1);
                                safe(fuel - 1, Task::IterT(*body, vl), s)
                                && safe(fuel - 1, Task::Run(*rest), denote(fuel - 1, Task::IterT(*body, vl), s)) }
                            _ => false },
                    }
                },
                Task::IterT(body, l) => match l {
                    VLst::Nil => true,
                    VLst::Cons(v, t) => {
                        let s1 = stk.push_back(*v);
                        safe(fuel - 1, Task::Run(body), s1)
                        && safe(fuel - 1, Task::IterT(body, *t), denote(fuel - 1, Task::Run(body), s1))
                    }
                }
            }
        }
    }
}

/// **Fuel monotonicity of `denote`** (over `Task`). The three `Iter*` arms are identical
/// modulo the matched collection constructor.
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
                        Instr::IterL(body) => if stk.len() >= 1 { match stk[stk.len() - 1] {
                            Value::LstV(vl) => { let s = stk.subsequence(0, stk.len() - 1);
                                lemma_mono(fuel - 1, fuel2 - 1, Task::IterT(*body, vl), s);
                                lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), denote(fuel - 1, Task::IterT(*body, vl), s)); }
                            _ => () } } else { () },
                        Instr::IterS(body) => if stk.len() >= 1 { match stk[stk.len() - 1] {
                            Value::SetV(vl) => { let s = stk.subsequence(0, stk.len() - 1);
                                lemma_mono(fuel - 1, fuel2 - 1, Task::IterT(*body, vl), s);
                                lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), denote(fuel - 1, Task::IterT(*body, vl), s)); }
                            _ => () } } else { () },
                        Instr::IterM(body) => if stk.len() >= 1 { match stk[stk.len() - 1] {
                            Value::MapV(vl) => { let s = stk.subsequence(0, stk.len() - 1);
                                lemma_mono(fuel - 1, fuel2 - 1, Task::IterT(*body, vl), s);
                                lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), denote(fuel - 1, Task::IterT(*body, vl), s)); }
                            _ => () } } else { () },
                    }
                },
                Task::IterT(body, l) => match l {
                    VLst::Nil => (),
                    VLst::Cons(v, t) => {
                        let s1 = stk.push_back(*v);
                        lemma_mono(fuel - 1, fuel2 - 1, Task::Run(body), s1);
                        lemma_mono(fuel - 1, fuel2 - 1, Task::IterT(body, *t), denote(fuel - 1, Task::Run(body), s1));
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
                        Instr::Push(v) => { lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), stk.push_back(v)); }
                        Instr::IterL(body) => if stk.len() >= 1 { match stk[stk.len() - 1] {
                            Value::LstV(vl) => { let s = stk.subsequence(0, stk.len() - 1);
                                lemma_safe_mono(fuel - 1, fuel2 - 1, Task::IterT(*body, vl), s);
                                lemma_mono(fuel - 1, fuel2 - 1, Task::IterT(*body, vl), s);
                                lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), denote(fuel - 1, Task::IterT(*body, vl), s)); }
                            _ => () } } else { () },
                        Instr::IterS(body) => if stk.len() >= 1 { match stk[stk.len() - 1] {
                            Value::SetV(vl) => { let s = stk.subsequence(0, stk.len() - 1);
                                lemma_safe_mono(fuel - 1, fuel2 - 1, Task::IterT(*body, vl), s);
                                lemma_mono(fuel - 1, fuel2 - 1, Task::IterT(*body, vl), s);
                                lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), denote(fuel - 1, Task::IterT(*body, vl), s)); }
                            _ => () } } else { () },
                        Instr::IterM(body) => if stk.len() >= 1 { match stk[stk.len() - 1] {
                            Value::MapV(vl) => { let s = stk.subsequence(0, stk.len() - 1);
                                lemma_safe_mono(fuel - 1, fuel2 - 1, Task::IterT(*body, vl), s);
                                lemma_mono(fuel - 1, fuel2 - 1, Task::IterT(*body, vl), s);
                                lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), denote(fuel - 1, Task::IterT(*body, vl), s)); }
                            _ => () } } else { () },
                    }
                },
                Task::IterT(body, l) => match l {
                    VLst::Nil => (),
                    VLst::Cons(v, t) => {
                        let s1 = stk.push_back(*v);
                        lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(body), s1);
                        lemma_mono(fuel - 1, fuel2 - 1, Task::Run(body), s1);
                        lemma_safe_mono(fuel - 1, fuel2 - 1, Task::IterT(body, *t), denote(fuel - 1, Task::Run(body), s1));
                    }
                }
            }
        }
    }
}

// === the real work-list ========================================================

pub enum Frame { Run(Box<Code>), IterFrame(Box<Code>, VLst) }

#[logic]
pub fn denote_frame(fuel: Int, f: Frame, stk: Seq<Value>) -> Seq<Value> {
    pearlite! { match f {
        Frame::Run(c) => denote(fuel, Task::Run(*c), stk),
        Frame::IterFrame(body, vlst) => denote(fuel, Task::IterT(*body, vlst), stk),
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
        Frame::IterFrame(body, vlst) => safe(fuel, Task::IterT(*body, vlst), stk),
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

/// One-step unfolds. Per-entry (matched constructor differs) + the shared `IterT` ones.
#[logic]
#[requires(fuel >= 1)]
#[requires(stk.len() >= 1)]
#[requires(stk[stk.len() - 1] == Value::LstV(vl))]
#[ensures(denote(fuel, Task::Run(Code::Op(Instr::IterL(Box::new(body)), Box::new(rest))), stk)
          == denote(fuel - 1, Task::Run(rest),
                 denote(fuel - 1, Task::IterT(body, vl), stk.subsequence(0, stk.len() - 1))))]
pub fn lemma_enter_l(fuel: Int, body: Code, rest: Code, vl: VLst, stk: Seq<Value>) {}
#[logic]
#[requires(fuel >= 1)]
#[requires(stk.len() >= 1)]
#[requires(stk[stk.len() - 1] == Value::SetV(vl))]
#[ensures(denote(fuel, Task::Run(Code::Op(Instr::IterS(Box::new(body)), Box::new(rest))), stk)
          == denote(fuel - 1, Task::Run(rest),
                 denote(fuel - 1, Task::IterT(body, vl), stk.subsequence(0, stk.len() - 1))))]
pub fn lemma_enter_s(fuel: Int, body: Code, rest: Code, vl: VLst, stk: Seq<Value>) {}
#[logic]
#[requires(fuel >= 1)]
#[requires(stk.len() >= 1)]
#[requires(stk[stk.len() - 1] == Value::MapV(vl))]
#[ensures(denote(fuel, Task::Run(Code::Op(Instr::IterM(Box::new(body)), Box::new(rest))), stk)
          == denote(fuel - 1, Task::Run(rest),
                 denote(fuel - 1, Task::IterT(body, vl), stk.subsequence(0, stk.len() - 1))))]
pub fn lemma_enter_m(fuel: Int, body: Code, rest: Code, vl: VLst, stk: Seq<Value>) {}

#[logic]
#[requires(fuel >= 1)]
#[ensures(denote(fuel, Task::IterT(body, VLst::Cons(Box::new(v), Box::new(t))), stk)
          == denote(fuel - 1, Task::IterT(body, t), denote(fuel - 1, Task::Run(body), stk.push_back(v))))]
pub fn lemma_iter_cons(fuel: Int, body: Code, v: Value, t: VLst, stk: Seq<Value>) {}
#[logic]
#[requires(fuel >= 1)]
#[ensures(denote(fuel, Task::IterT(body, VLst::Nil), stk) == stk)]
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
    match c { Code::Halt => Code::Halt, Code::Op(i, k) => Code::Op(clone_instr(i), Box::new(clone_code(k))) }
}
#[trusted]
#[ensures(result == *i)]
fn clone_instr(i: &Instr) -> Instr {
    match i {
        Instr::Push(v) => Instr::Push(clone_value(v)),
        Instr::IterL(b) => Instr::IterL(Box::new(clone_code(b))),
        Instr::IterS(b) => Instr::IterS(Box::new(clone_code(b))),
        Instr::IterM(b) => Instr::IterM(Box::new(clone_code(b))),
    }
}
#[trusted]
#[ensures(result == *v)]
fn clone_value(v: &Value) -> Value {
    match v {
        Value::Int(n) => Value::Int(*n), Value::Bool(b) => Value::Bool(*b), Value::Pair(a, b) => Value::Pair(*a, *b),
        Value::LstV(l) => Value::LstV(clone_vlst(l)), Value::SetV(l) => Value::SetV(clone_vlst(l)), Value::MapV(l) => Value::MapV(clone_vlst(l)),
    }
}
#[trusted]
#[ensures(result == *l)]
fn clone_vlst(l: &VLst) -> VLst {
    match l { VLst::Nil => VLst::Nil, VLst::Cons(h, t) => VLst::Cons(Box::new(clone_value(h)), Box::new(clone_vlst(t))) }
}

/// **One work-list step**. Preserves the recursive denotation and safety invariant.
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
                    Instr::IterL(body) => {
                        let bodyc = snapshot!(*body);
                        let vl = match stack.pop() { Value::LstV(l) => l, _ => return false };
                        let s = snapshot!(stack@);
                        let vlc = snapshot!(vl);
                        proof_assert!((*s).ext_eq((*s0).subsequence(0, (*s0).len() - 1)));
                        proof_assert!((*s0)[(*s0).len() - 1] == Value::LstV(*vlc));
                        frames.push(Frame::Run(rest));
                        frames.push(Frame::IterFrame(Box::new(clone_code(&body)), vl));
                        proof_assert!(lemma_enter_l(*fuel, *bodyc, *restc, *vlc, *s0);
                            lemma_mono(*fuel - 1, *fuel, Task::IterT(*bodyc, *vlc), *s);
                            lemma_safe_mono(*fuel - 1, *fuel, Task::IterT(*bodyc, *vlc), *s);
                            lemma_mono(*fuel - 1, *fuel, Task::Run(*restc), denote(*fuel - 1, Task::IterT(*bodyc, *vlc), *s));
                            lemma_safe_mono(*fuel - 1, *fuel, Task::Run(*restc), denote(*fuel - 1, Task::IterT(*bodyc, *vlc), *s));
                            lemma_frames_push(*fuel, (*below).push_back(Frame::Run(Box::new(*restc))), Frame::IterFrame(Box::new(*bodyc), *vlc), *s);
                            lemma_safe_frames_push(*fuel, (*below).push_back(Frame::Run(Box::new(*restc))), Frame::IterFrame(Box::new(*bodyc), *vlc), *s);
                            lemma_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)), denote_frame(*fuel, Frame::IterFrame(Box::new(*bodyc), *vlc), *s));
                            lemma_safe_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)), denote_frame(*fuel, Frame::IterFrame(Box::new(*bodyc), *vlc), *s));
                            lemma_frames_push(*fuel, *below, *top, *s0);
                            lemma_safe_frames_push(*fuel, *below, *top, *s0); true);
                        proof_assert!(denote_frames(*fuel, frames@, stack@) == *inv);
                        proof_assert!(safe_frames(*fuel, frames@, stack@));
                        true
                    }
                    Instr::IterS(body) => {
                        let bodyc = snapshot!(*body);
                        let vl = match stack.pop() { Value::SetV(l) => l, _ => return false };
                        let s = snapshot!(stack@);
                        let vlc = snapshot!(vl);
                        proof_assert!((*s).ext_eq((*s0).subsequence(0, (*s0).len() - 1)));
                        proof_assert!((*s0)[(*s0).len() - 1] == Value::SetV(*vlc));
                        frames.push(Frame::Run(rest));
                        frames.push(Frame::IterFrame(Box::new(clone_code(&body)), vl));
                        proof_assert!(lemma_enter_s(*fuel, *bodyc, *restc, *vlc, *s0);
                            lemma_mono(*fuel - 1, *fuel, Task::IterT(*bodyc, *vlc), *s);
                            lemma_safe_mono(*fuel - 1, *fuel, Task::IterT(*bodyc, *vlc), *s);
                            lemma_mono(*fuel - 1, *fuel, Task::Run(*restc), denote(*fuel - 1, Task::IterT(*bodyc, *vlc), *s));
                            lemma_safe_mono(*fuel - 1, *fuel, Task::Run(*restc), denote(*fuel - 1, Task::IterT(*bodyc, *vlc), *s));
                            lemma_frames_push(*fuel, (*below).push_back(Frame::Run(Box::new(*restc))), Frame::IterFrame(Box::new(*bodyc), *vlc), *s);
                            lemma_safe_frames_push(*fuel, (*below).push_back(Frame::Run(Box::new(*restc))), Frame::IterFrame(Box::new(*bodyc), *vlc), *s);
                            lemma_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)), denote_frame(*fuel, Frame::IterFrame(Box::new(*bodyc), *vlc), *s));
                            lemma_safe_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)), denote_frame(*fuel, Frame::IterFrame(Box::new(*bodyc), *vlc), *s));
                            lemma_frames_push(*fuel, *below, *top, *s0);
                            lemma_safe_frames_push(*fuel, *below, *top, *s0); true);
                        proof_assert!(denote_frames(*fuel, frames@, stack@) == *inv);
                        proof_assert!(safe_frames(*fuel, frames@, stack@));
                        true
                    }
                    Instr::IterM(body) => {
                        let bodyc = snapshot!(*body);
                        let vl = match stack.pop() { Value::MapV(l) => l, _ => return false };
                        let s = snapshot!(stack@);
                        let vlc = snapshot!(vl);
                        proof_assert!((*s).ext_eq((*s0).subsequence(0, (*s0).len() - 1)));
                        proof_assert!((*s0)[(*s0).len() - 1] == Value::MapV(*vlc));
                        frames.push(Frame::Run(rest));
                        frames.push(Frame::IterFrame(Box::new(clone_code(&body)), vl));
                        proof_assert!(lemma_enter_m(*fuel, *bodyc, *restc, *vlc, *s0);
                            lemma_mono(*fuel - 1, *fuel, Task::IterT(*bodyc, *vlc), *s);
                            lemma_safe_mono(*fuel - 1, *fuel, Task::IterT(*bodyc, *vlc), *s);
                            lemma_mono(*fuel - 1, *fuel, Task::Run(*restc), denote(*fuel - 1, Task::IterT(*bodyc, *vlc), *s));
                            lemma_safe_mono(*fuel - 1, *fuel, Task::Run(*restc), denote(*fuel - 1, Task::IterT(*bodyc, *vlc), *s));
                            lemma_frames_push(*fuel, (*below).push_back(Frame::Run(Box::new(*restc))), Frame::IterFrame(Box::new(*bodyc), *vlc), *s);
                            lemma_safe_frames_push(*fuel, (*below).push_back(Frame::Run(Box::new(*restc))), Frame::IterFrame(Box::new(*bodyc), *vlc), *s);
                            lemma_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)), denote_frame(*fuel, Frame::IterFrame(Box::new(*bodyc), *vlc), *s));
                            lemma_safe_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)), denote_frame(*fuel, Frame::IterFrame(Box::new(*bodyc), *vlc), *s));
                            lemma_frames_push(*fuel, *below, *top, *s0);
                            lemma_safe_frames_push(*fuel, *below, *top, *s0); true);
                        proof_assert!(denote_frames(*fuel, frames@, stack@) == *inv);
                        proof_assert!(safe_frames(*fuel, frames@, stack@));
                        true
                    }
                }
            }
        },
        Frame::IterFrame(body, vlst) => {
            let s0 = snapshot!(stack@);
            let bodyc = snapshot!(*body);
            match vlst {
                VLst::Nil => {
                    proof_assert!(
                        lemma_iter_nil(*fuel, *bodyc, *s0);
                        lemma_frames_push(*fuel, *below, *top, *s0);
                        lemma_safe_frames_push(*fuel, *below, *top, *s0);
                        denote_frame(*fuel, *top, *s0) == *s0; true);
                    proof_assert!(denote_frames(*fuel, frames@, stack@) == *inv);
                    proof_assert!(safe_frames(*fuel, frames@, stack@));
                    true
                }
                VLst::Cons(v, t) => {
                    let vc = snapshot!(*v);
                    let tc = snapshot!(*t);
                    stack.push(*v);
                    let s1 = snapshot!(stack@);
                    proof_assert!((*s1).ext_eq((*s0).push_back(*vc)));
                    frames.push(Frame::IterFrame(Box::new(clone_code(&body)), *t));
                    let x1 = snapshot!(frames@);
                    frames.push(Frame::Run(Box::new(clone_code(&body))));
                    proof_assert!(
                        lemma_iter_cons(*fuel, *bodyc, *vc, *tc, *s0);
                        lemma_mono(*fuel - 1, *fuel, Task::Run(*bodyc), *s1);
                        lemma_safe_mono(*fuel - 1, *fuel, Task::Run(*bodyc), *s1);
                        lemma_mono(*fuel - 1, *fuel, Task::IterT(*bodyc, *tc), denote(*fuel - 1, Task::Run(*bodyc), *s1));
                        lemma_safe_mono(*fuel - 1, *fuel, Task::IterT(*bodyc, *tc), denote(*fuel - 1, Task::Run(*bodyc), *s1));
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

/// **THE WORK-LIST THEOREM (ITER over list/set/map).**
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
