//! **Work-list `LOOP_LEFT` — real `Vec<Frame>` driver (frame #4, `LoopLeftBody`).**
//!
//! Raises the production-driver coverage from `LOOP`+`DIP` to also `LOOP_LEFT`: the
//! `LoopLeftBody` frame (MIR's `InterpFrame::LoopLeftBody`) dispatches on an `Or`
//! value, pushes the carried payload, and on `Left` **re-pushes itself** to iterate.
//! Proven `run ≡ denote_frames` for `PUSH`+`LOOP_LEFT` — the frame ordering and the
//! self-re-push are machine-checked, not just the recursive semantics.
//!
//! Structurally identical to the `LOOP` work-list spike (fuel monotonicity, frame
//! machinery, `run_step`/`run`); the only change is the guard discipline:
//!   `LOOP_LEFT body / (Left a) : S  =>  body / a : S`, then re-check the new top;
//!   `LOOP_LEFT body / (Right b) : S =>  b : S`            (exit, payload kept).

use creusot_std::prelude::*;

/// `Or(is_left, payload)` models `Left payload` (`is_left`) / `Right payload`.
pub enum Value { Int(i64), Bool(bool), Or(bool, i64) }
pub enum Instr { Push(Value), LoopLeft(Box<Code>) }
pub enum Code { Halt, Op(Instr, Box<Code>) }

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

/// **Fuel monotonicity of `denote`.**
#[logic]
#[variant(fuel)]
#[requires(safe(fuel, code, stk))]
#[requires(fuel <= fuel2)]
#[ensures(denote(fuel2, code, stk) == denote(fuel, code, stk))]
pub fn lemma_mono(fuel: Int, fuel2: Int, code: Code, stk: Seq<Value>) {
    pearlite! {
        if fuel <= 0 { () }
        else {
            match code {
                Code::Halt => (),
                Code::Op(instr, rest) => match instr {
                    Instr::Push(v) => { lemma_mono(fuel - 1, fuel2 - 1, *rest, stk.push_back(v)); }
                    Instr::LoopLeft(body) => {
                        if stk.len() >= 1 {
                            match stk[stk.len() - 1] {
                                Value::Or(is_left, payload) => {
                                    let s = stk.subsequence(0, stk.len() - 1).push_back(Value::Int(payload));
                                    if is_left {
                                        lemma_mono(fuel - 1, fuel2 - 1, *body, s);
                                        let d_body = denote(fuel - 1, *body, s);
                                        lemma_mono(fuel - 1, fuel2 - 1, loopleft_of(*body), d_body);
                                        let stk1 = denote(fuel - 1, loopleft_of(*body), d_body);
                                        lemma_mono(fuel - 1, fuel2 - 1, *rest, stk1);
                                    } else {
                                        lemma_mono(fuel - 1, fuel2 - 1, *rest, s);
                                    }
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

/// **Fuel monotonicity of `safe`.**
#[logic]
#[variant(fuel)]
#[requires(safe(fuel, code, stk))]
#[requires(fuel <= fuel2)]
#[ensures(safe(fuel2, code, stk))]
pub fn lemma_safe_mono(fuel: Int, fuel2: Int, code: Code, stk: Seq<Value>) {
    pearlite! {
        if fuel <= 0 { () }
        else {
            match code {
                Code::Halt => (),
                Code::Op(instr, rest) => match instr {
                    Instr::Push(v) => { lemma_safe_mono(fuel - 1, fuel2 - 1, *rest, stk.push_back(v)); }
                    Instr::LoopLeft(body) => {
                        if stk.len() >= 1 {
                            match stk[stk.len() - 1] {
                                Value::Or(is_left, payload) => {
                                    let s = stk.subsequence(0, stk.len() - 1).push_back(Value::Int(payload));
                                    if is_left {
                                        lemma_safe_mono(fuel - 1, fuel2 - 1, *body, s);
                                        let d_body = denote(fuel - 1, *body, s);
                                        lemma_mono(fuel - 1, fuel2 - 1, *body, s);
                                        lemma_safe_mono(fuel - 1, fuel2 - 1, loopleft_of(*body), d_body);
                                        let stk1 = denote(fuel - 1, loopleft_of(*body), d_body);
                                        lemma_mono(fuel - 1, fuel2 - 1, loopleft_of(*body), d_body);
                                        lemma_safe_mono(fuel - 1, fuel2 - 1, *rest, stk1);
                                    } else {
                                        lemma_safe_mono(fuel - 1, fuel2 - 1, *rest, s);
                                    }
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

// === the real work-list: a `Vec<Frame>` driver =================================

/// `Run(code)` = `NextInstr`; `LoopLeftBody(body)` re-checks the `Or` guard (re-pushes itself).
pub enum Frame { Run(Box<Code>), LoopLeftBody(Box<Code>) }

#[logic]
pub fn denote_frame(fuel: Int, f: Frame, stk: Seq<Value>) -> Seq<Value> {
    pearlite! {
        match f {
            Frame::Run(c) => denote(fuel, *c, stk),
            Frame::LoopLeftBody(b) => denote(fuel, loopleft_of(*b), stk),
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
            Frame::Run(c) => safe(fuel, *c, stk),
            Frame::LoopLeftBody(b) => safe(fuel, loopleft_of(*b), stk),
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

/// **`LOOP_LEFT` one-step reductions** of `Op(LoopLeft(body), rest)`: with `Or(_, p)`
/// on top, `denote` pushes `Int(p)` and (Left) runs body+re-enter, or (Right) exits —
/// each at `fuel-1`. Proved in isolation (the `denote` unfold the SMT does not perform
/// when buried in `run_step`'s context). Mirrors `lemma_loop_true` for the LOOP spike.
#[logic]
#[requires(fuel >= 1)]
#[requires(stk.len() >= 1)]
#[requires(stk[stk.len() - 1] == Value::Or(true, payload))]
#[ensures(denote(fuel, Code::Op(Instr::LoopLeft(Box::new(body)), Box::new(rest)), stk)
          == denote(fuel - 1, rest,
                 denote(fuel - 1, loopleft_of(body),
                     denote(fuel - 1, body, stk.subsequence(0, stk.len() - 1).push_back(Value::Int(payload))))))]
pub fn lemma_loopleft_left(fuel: Int, body: Code, rest: Code, stk: Seq<Value>, payload: i64) {}

#[logic]
#[requires(fuel >= 1)]
#[requires(stk.len() >= 1)]
#[requires(stk[stk.len() - 1] == Value::Or(false, payload))]
#[ensures(denote(fuel, Code::Op(Instr::LoopLeft(Box::new(body)), Box::new(rest)), stk)
          == denote(fuel - 1, rest, stk.subsequence(0, stk.len() - 1).push_back(Value::Int(payload))))]
pub fn lemma_loopleft_right(fuel: Int, body: Code, rest: Code, stk: Seq<Value>, payload: i64) {}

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
        Instr::LoopLeft(b) => Instr::LoopLeft(Box::new(clone_code(b))),
    }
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

/// **One work-list step** (dip_step-style extraction). Preserves both the recursive
/// denotation and the safety invariant. `false` ⇒ ill-typed guard (ruled out by `safe`).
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
                    proof_assert!(lemma_mono(*fuel - 1, *fuel, *restc, (*s0).push_back(*vc)); true);
                    proof_assert!(lemma_safe_mono(*fuel - 1, *fuel, *restc, (*s0).push_back(*vc)); true);
                    proof_assert!(lemma_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)), (*s0).push_back(*vc)); true);
                    proof_assert!(lemma_safe_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)), (*s0).push_back(*vc)); true);
                    proof_assert!(lemma_frames_push(*fuel, *below, *top, *s0); true);
                    proof_assert!(lemma_safe_frames_push(*fuel, *below, *top, *s0); true);
                    proof_assert!(denote_frames(*fuel, frames@, stack@) == *inv);
                    proof_assert!(safe_frames(*fuel, frames@, stack@));
                    true
                }
                Instr::LoopLeft(body) => {
                    let s0 = snapshot!(stack@);
                    let (is_left, payload) = match stack.pop() {
                        Value::Or(l, p) => (l, p),
                        _ => return false,
                    };
                    stack.push(Value::Int(payload));
                    let s = snapshot!(stack@);
                    proof_assert!((*s).ext_eq((*s0).subsequence(0, (*s0).len() - 1).push_back(Value::Int(payload))));
                    proof_assert!((*s0)[(*s0).len() - 1] == Value::Or(is_left, payload));
                    let restc = snapshot!(*rest);
                    let bodyc = snapshot!(*body);
                    frames.push(Frame::Run(rest));
                    if is_left {
                        frames.push(Frame::LoopLeftBody(Box::new(clone_code(&body))));
                        let x1 = snapshot!(frames@);
                        frames.push(Frame::Run(Box::new(clone_code(&body))));
                        // Bridge the lemma's RHS stack (s0.subseq.push_back(Int(payload)))
                        // to the *s snapshot, so `denote` over it lines up under congruence.
                        proof_assert!(
                            (*s0).subsequence(0, (*s0).len() - 1).push_back(Value::Int(payload)) == *s);
                        proof_assert!(
                            denote(*fuel - 1, *bodyc,
                                (*s0).subsequence(0, (*s0).len() - 1).push_back(Value::Int(payload)))
                            == denote(*fuel - 1, *bodyc, *s));
                        proof_assert!(
                            lemma_loopleft_left(*fuel, *bodyc, *restc, *s0, payload);
                            lemma_mono(*fuel - 1, *fuel, *bodyc, *s);
                            lemma_safe_mono(*fuel - 1, *fuel, *bodyc, *s);
                            lemma_mono(*fuel - 1, *fuel, loopleft_of(*bodyc), denote(*fuel - 1, *bodyc, *s));
                            lemma_safe_mono(*fuel - 1, *fuel, loopleft_of(*bodyc), denote(*fuel - 1, *bodyc, *s));
                            lemma_mono(*fuel - 1, *fuel, *restc,
                                       denote(*fuel - 1, loopleft_of(*bodyc), denote(*fuel - 1, *bodyc, *s)));
                            lemma_safe_mono(*fuel - 1, *fuel, *restc,
                                       denote(*fuel - 1, loopleft_of(*bodyc), denote(*fuel - 1, *bodyc, *s)));
                            true);
                        proof_assert!(
                            lemma_frames_push(*fuel, *x1, Frame::Run(Box::new(*bodyc)), *s);
                            lemma_safe_frames_push(*fuel, *x1, Frame::Run(Box::new(*bodyc)), *s);
                            lemma_frames_push(*fuel, (*below).push_back(Frame::Run(Box::new(*restc))),
                                Frame::LoopLeftBody(Box::new(*bodyc)),
                                denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s));
                            lemma_safe_frames_push(*fuel, (*below).push_back(Frame::Run(Box::new(*restc))),
                                Frame::LoopLeftBody(Box::new(*bodyc)),
                                denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s));
                            lemma_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)),
                                denote_frame(*fuel, Frame::LoopLeftBody(Box::new(*bodyc)),
                                    denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s)));
                            lemma_safe_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)),
                                denote_frame(*fuel, Frame::LoopLeftBody(Box::new(*bodyc)),
                                    denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s)));
                            lemma_frames_push(*fuel, *below, *top, *s0);
                            lemma_safe_frames_push(*fuel, *below, *top, *s0);
                            true);
                        proof_assert!(denote_frames(*fuel, frames@, stack@) == *inv);
                        proof_assert!(safe_frames(*fuel, frames@, stack@));
                    } else {
                        proof_assert!(
                            lemma_loopleft_right(*fuel, *bodyc, *restc, *s0, payload);
                            lemma_mono(*fuel - 1, *fuel, *restc, *s);
                            lemma_safe_mono(*fuel - 1, *fuel, *restc, *s);
                            lemma_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)), *s);
                            lemma_safe_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)), *s);
                            lemma_frames_push(*fuel, *below, *top, *s0);
                            lemma_safe_frames_push(*fuel, *below, *top, *s0);
                            true);
                        proof_assert!(denote_frames(*fuel, frames@, stack@) == *inv);
                        proof_assert!(safe_frames(*fuel, frames@, stack@));
                    }
                    true
                }
            },
        },
        Frame::LoopLeftBody(body) => {
            let s0 = snapshot!(stack@);
            let (is_left, payload) = match stack.pop() {
                Value::Or(l, p) => (l, p),
                _ => return false,
            };
            stack.push(Value::Int(payload));
            let s = snapshot!(stack@);
            proof_assert!((*s).ext_eq((*s0).subsequence(0, (*s0).len() - 1).push_back(Value::Int(payload))));
            proof_assert!((*s0)[(*s0).len() - 1] == Value::Or(is_left, payload));
            let bodyc = snapshot!(*body);
            if is_left {
                frames.push(Frame::LoopLeftBody(Box::new(clone_code(&body))));
                let x1 = snapshot!(frames@);
                frames.push(Frame::Run(Box::new(clone_code(&body))));
                proof_assert!(
                    lemma_loopleft_left(*fuel, *bodyc, Code::Halt, *s0, payload);
                    lemma_mono(*fuel - 1, *fuel, *bodyc, *s);
                    lemma_safe_mono(*fuel - 1, *fuel, *bodyc, *s);
                    lemma_mono(*fuel - 1, *fuel, loopleft_of(*bodyc), denote(*fuel - 1, *bodyc, *s));
                    lemma_safe_mono(*fuel - 1, *fuel, loopleft_of(*bodyc), denote(*fuel - 1, *bodyc, *s));
                    true);
                proof_assert!(
                    lemma_frames_push(*fuel, *x1, Frame::Run(Box::new(*bodyc)), *s);
                    lemma_safe_frames_push(*fuel, *x1, Frame::Run(Box::new(*bodyc)), *s);
                    lemma_frames_push(*fuel, *below, Frame::LoopLeftBody(Box::new(*bodyc)),
                        denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s));
                    lemma_safe_frames_push(*fuel, *below, Frame::LoopLeftBody(Box::new(*bodyc)),
                        denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s));
                    lemma_frames_push(*fuel, *below, *top, *s0);
                    lemma_safe_frames_push(*fuel, *below, *top, *s0);
                    true);
                proof_assert!(denote_frames(*fuel, frames@, stack@) == *inv);
                proof_assert!(safe_frames(*fuel, frames@, stack@));
            } else {
                proof_assert!(
                    lemma_loopleft_right(*fuel, *bodyc, Code::Halt, *s0, payload);
                    lemma_frames_push(*fuel, *below, *top, *s0);
                    lemma_safe_frames_push(*fuel, *below, *top, *s0);
                    denote_frame(*fuel, *top, *s0) == *s;
                    true);
                proof_assert!(denote_frames(*fuel, frames@, stack@) == *inv);
                proof_assert!(safe_frames(*fuel, frames@, stack@));
            }
            true
        }
    }
}

/// **THE WORK-LIST THEOREM (LOOP_LEFT).** The real `Vec<Frame>` driver computes the
/// recursive denotation for `PUSH`+`LOOP_LEFT`. Trivial over `run_step`.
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
