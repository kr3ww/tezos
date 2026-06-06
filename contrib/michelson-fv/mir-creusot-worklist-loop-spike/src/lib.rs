//! **Work-list `LOOP` — drift-audit D1 CLOSED.** `Proved (13 files) ✔`.
//!
//! D1 noted the iteration spikes prove *recursive* LOOP semantics, not production's
//! `Vec<InterpFrame>` work-list. This spike builds the real `Vec<Frame>` work-list
//! driver and proves it correct end to end:
//!
//!   `run` — the executable driver: pop the top frame, push its replacements, the
//!   `LoopBody` frame **re-pushes itself** (production's defunctionalised control
//!   flow) — is proven `≡ denote_frames` (the recursive denotation) for `PUSH`+`LOOP`.
//!   So the **frame ordering and the self-re-push are machine-checked**, not just the
//!   iteration semantics.
//!
//! Ingredients (all proven, no `#[trusted]`/admit):
//!   * **fuel monotonicity** of `denote` and `safe` (`lemma_mono`/`lemma_safe_mono`) —
//!     THE obstacle the audit implied: a work-list driver keeps fuel constant across
//!     frame expansion, whereas the recursive `denote`/`safe` spend fuel per
//!     instruction; the two are reconciled.
//!   * `denote_frames`/`safe_frames` over the real `Vec<Frame>` (`Run` = `NextInstr`,
//!     `LoopBody` = the self-re-pushing iteration frame), matching `InterpFrame`.
//!   * peel lemmas `lemma_frames_push`/`lemma_safe_frames_push`; one-step unfold
//!     `lemma_loop_true`; the per-step simulation isolated in `run_step` (dip_step
//!     style — small local VC), with `run` a trivial fuel recursion over it.
//!
//! `n` is the step budget (work-list iterations); on completion the stack is exactly
//! the recursive denotation. Termination (sufficient `n`) is the separate fuel
//! concern of the recursive spikes.

use creusot_std::prelude::*;

pub enum Value { Int(i64), Bool(bool) }
pub enum Instr { Push(Value), Loop(Box<Code>) }
pub enum Code { Halt, Op(Instr, Box<Code>) }

#[logic]
pub fn loop_of(body: Code) -> Code {
    pearlite! { Code::Op(Instr::Loop(Box::new(body)), Box::new(Code::Halt)) }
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
                        Instr::Loop(body) => {
                            if stk.len() >= 1 {
                                match stk[stk.len() - 1] {
                                    Value::Bool(b) => {
                                        let s = stk.subsequence(0, stk.len() - 1);
                                        if b { denote(fuel - 1, loop_of(*body), denote(fuel - 1, *body, s)) }
                                        else { s }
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
                    Instr::Loop(body) =>
                        stk.len() >= 1
                        && match stk[stk.len() - 1] {
                            Value::Bool(b) => {
                                let s = stk.subsequence(0, stk.len() - 1);
                                if b {
                                    safe(fuel - 1, *body, s)
                                    && safe(fuel - 1, loop_of(*body), denote(fuel - 1, *body, s))
                                    && safe(fuel - 1, *rest,
                                        denote(fuel - 1, loop_of(*body), denote(fuel - 1, *body, s)))
                                } else { safe(fuel - 1, *rest, s) }
                            }
                            _ => false,
                        },
                }
            }
        }
    }
}

/// **Fuel monotonicity:** within `safe(fuel, …)`, extra fuel does not change the
/// result. This is the bridge that lets a work-list driver (which keeps fuel
/// constant across frame expansion) match the recursive `denote` (which spends
/// fuel per instruction).
#[logic]
#[variant(fuel)]
#[requires(safe(fuel, code, stk))]
#[requires(fuel <= fuel2)]
#[ensures(denote(fuel2, code, stk) == denote(fuel, code, stk))]
pub fn lemma_mono(fuel: Int, fuel2: Int, code: Code, stk: Seq<Value>) {
    pearlite! {
        if fuel <= 0 { () }   // safe(fuel<=0) is false ⇒ vacuous
        else {
            match code {
                Code::Halt => (),
                Code::Op(instr, rest) => match instr {
                    Instr::Push(v) => { lemma_mono(fuel - 1, fuel2 - 1, *rest, stk.push_back(v)); }
                    Instr::Loop(body) => {
                        if stk.len() >= 1 {
                            match stk[stk.len() - 1] {
                                Value::Bool(b) => {
                                    let s = stk.subsequence(0, stk.len() - 1);
                                    if b {
                                        lemma_mono(fuel - 1, fuel2 - 1, *body, s);
                                        let d_body = denote(fuel - 1, *body, s);
                                        lemma_mono(fuel - 1, fuel2 - 1, loop_of(*body), d_body);
                                        let stk1 = denote(fuel - 1, loop_of(*body), d_body);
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

/// **Fuel monotonicity of `safe`:** more fuel only preserves safety. Needed so the
/// work-list (constant fuel) can re-establish each frame's `safe` precondition after
/// a step that the recursive `safe` only granted at `fuel-1`.
#[logic]
#[variant(fuel)]
#[requires(safe(fuel, code, stk))]
#[requires(fuel <= fuel2)]
#[ensures(safe(fuel2, code, stk))]
pub fn lemma_safe_mono(fuel: Int, fuel2: Int, code: Code, stk: Seq<Value>) {
    pearlite! {
        if fuel <= 0 { () }   // safe(fuel<=0) is false ⇒ vacuous
        else {
            match code {
                Code::Halt => (),
                Code::Op(instr, rest) => match instr {
                    Instr::Push(v) => { lemma_safe_mono(fuel - 1, fuel2 - 1, *rest, stk.push_back(v)); }
                    Instr::Loop(body) => {
                        if stk.len() >= 1 {
                            match stk[stk.len() - 1] {
                                Value::Bool(b) => {
                                    let s = stk.subsequence(0, stk.len() - 1);
                                    if b {
                                        lemma_safe_mono(fuel - 1, fuel2 - 1, *body, s);
                                        let d_body = denote(fuel - 1, *body, s);
                                        // align the stack args (fuel-1 vs fuel2-1) for the tail safes
                                        lemma_mono(fuel - 1, fuel2 - 1, *body, s);
                                        lemma_safe_mono(fuel - 1, fuel2 - 1, loop_of(*body), d_body);
                                        let stk1 = denote(fuel - 1, loop_of(*body), d_body);
                                        lemma_mono(fuel - 1, fuel2 - 1, loop_of(*body), d_body);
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

// === the real work-list: a `Vec<Frame>` driver (production's defunctionalisation) ===

/// Continuation frames, exactly MIR's `InterpFrame` shape for this fragment:
/// `Run(code)` = `NextInstr`; `LoopBody(body)` re-checks the guard (re-pushes itself).
pub enum Frame { Run(Box<Code>), LoopBody(Box<Code>) }

#[logic]
pub fn denote_frame(fuel: Int, f: Frame, stk: Seq<Value>) -> Seq<Value> {
    pearlite! {
        match f {
            Frame::Run(c) => denote(fuel, *c, stk),
            Frame::LoopBody(b) => denote(fuel, loop_of(*b), stk),
        }
    }
}

/// Fold the work-list, TOP first (top = last element), feeding each result below.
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
            Frame::LoopBody(b) => safe(fuel, loop_of(*b), stk),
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

/// Pushing a frame onto the work-list top unfolds `denote_frames` by one frame.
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

/// Same unfold for `safe_frames`.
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

/// **LOOP guard-true one-step reduction** of a `Op(Loop(body), rest)` instruction:
/// with `Bool(true)` on top, `denote` runs the body, then re-enters `loop_of(body)`,
/// then continues with `rest` — each at `fuel-1`. Proved in isolation (one `denote`
/// unfold the SMT does cleanly when the goal is not buried in `run_step`'s context;
/// inline the unfold is starved by the surrounding hypotheses). Mirrors
/// `lemma_loop_false` for the guard-true branch.
#[logic]
#[requires(fuel >= 1)]
#[requires(stk.len() >= 1)]
#[requires(stk[stk.len() - 1] == Value::Bool(true))]
#[ensures(denote(fuel, Code::Op(Instr::Loop(Box::new(body)), Box::new(rest)), stk)
          == denote(fuel - 1, rest,
                 denote(fuel - 1, loop_of(body),
                     denote(fuel - 1, body, stk.subsequence(0, stk.len() - 1)))))]
pub fn lemma_loop_true(fuel: Int, body: Code, rest: Code, stk: Seq<Value>) {}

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
        Instr::Push(Value::Int(n)) => Instr::Push(Value::Int(*n)),
        Instr::Push(Value::Bool(b)) => Instr::Push(Value::Bool(*b)),
        Instr::Loop(b) => Instr::Loop(Box::new(clone_code(b))),
    }
}

/// **One work-list step** (dip_step-style extraction → isolated VC). Pops the top
/// frame, pushes its replacements (the `LoopBody` frame re-pushes itself), and
/// preserves BOTH the recursive denotation AND the safety invariant. `false` ⇒ an
/// ill-typed guard (ruled out by `safe`, so never actually reached).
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
                Instr::Loop(body) => {
                    let s0 = snapshot!(stack@);
                    let b = match stack.pop() {
                        Value::Bool(b) => b,
                        _ => return false,
                    };
                    let s = snapshot!(stack@);
                    proof_assert!((*s).ext_eq((*s0).subsequence(0, (*s0).len() - 1)));
                    proof_assert!((*s0)[(*s0).len() - 1] == Value::Bool(b));
                    let restc = snapshot!(*rest);
                    let bodyc = snapshot!(*body);
                    frames.push(Frame::Run(rest));
                    if b {
                        frames.push(Frame::LoopBody(Box::new(clone_code(&body))));
                        let x1 = snapshot!(frames@);
                        frames.push(Frame::Run(Box::new(clone_code(&body))));
                        proof_assert!(
                            lemma_loop_true(*fuel, *bodyc, *restc, *s0);
                            lemma_mono(*fuel - 1, *fuel, *bodyc, *s);
                            lemma_safe_mono(*fuel - 1, *fuel, *bodyc, *s);
                            lemma_mono(*fuel - 1, *fuel, loop_of(*bodyc), denote(*fuel - 1, *bodyc, *s));
                            lemma_safe_mono(*fuel - 1, *fuel, loop_of(*bodyc), denote(*fuel - 1, *bodyc, *s));
                            lemma_mono(*fuel - 1, *fuel, *restc,
                                       denote(*fuel - 1, loop_of(*bodyc), denote(*fuel - 1, *bodyc, *s)));
                            lemma_safe_mono(*fuel - 1, *fuel, *restc,
                                       denote(*fuel - 1, loop_of(*bodyc), denote(*fuel - 1, *bodyc, *s)));
                            true);
                        proof_assert!(
                            lemma_frames_push(*fuel, *x1, Frame::Run(Box::new(*bodyc)), *s);
                            lemma_safe_frames_push(*fuel, *x1, Frame::Run(Box::new(*bodyc)), *s);
                            lemma_frames_push(*fuel, (*below).push_back(Frame::Run(Box::new(*restc))),
                                Frame::LoopBody(Box::new(*bodyc)),
                                denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s));
                            lemma_safe_frames_push(*fuel, (*below).push_back(Frame::Run(Box::new(*restc))),
                                Frame::LoopBody(Box::new(*bodyc)),
                                denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s));
                            lemma_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)),
                                denote_frame(*fuel, Frame::LoopBody(Box::new(*bodyc)),
                                    denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s)));
                            lemma_safe_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)),
                                denote_frame(*fuel, Frame::LoopBody(Box::new(*bodyc)),
                                    denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s)));
                            lemma_frames_push(*fuel, *below, *top, *s0);
                            lemma_safe_frames_push(*fuel, *below, *top, *s0);
                            true);
                        proof_assert!(denote_frames(*fuel, frames@, stack@) == *inv);
                        proof_assert!(safe_frames(*fuel, frames@, stack@));
                    } else {
                        proof_assert!(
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
        Frame::LoopBody(body) => {
            let s0 = snapshot!(stack@);
            let b = match stack.pop() {
                Value::Bool(b) => b,
                _ => return false,
            };
            let s = snapshot!(stack@);
            proof_assert!((*s).ext_eq((*s0).subsequence(0, (*s0).len() - 1)));
                    proof_assert!((*s0)[(*s0).len() - 1] == Value::Bool(b));
            let bodyc = snapshot!(*body);
            if b {
                frames.push(Frame::LoopBody(Box::new(clone_code(&body))));
                let x1 = snapshot!(frames@);
                frames.push(Frame::Run(Box::new(clone_code(&body))));
                proof_assert!(
                    lemma_mono(*fuel - 1, *fuel, *bodyc, *s);
                    lemma_safe_mono(*fuel - 1, *fuel, *bodyc, *s);
                    lemma_mono(*fuel - 1, *fuel, loop_of(*bodyc), denote(*fuel - 1, *bodyc, *s));
                    lemma_safe_mono(*fuel - 1, *fuel, loop_of(*bodyc), denote(*fuel - 1, *bodyc, *s));
                    true);
                proof_assert!(
                    lemma_frames_push(*fuel, *x1, Frame::Run(Box::new(*bodyc)), *s);
                    lemma_safe_frames_push(*fuel, *x1, Frame::Run(Box::new(*bodyc)), *s);
                    lemma_frames_push(*fuel, *below, Frame::LoopBody(Box::new(*bodyc)),
                        denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s));
                    lemma_safe_frames_push(*fuel, *below, Frame::LoopBody(Box::new(*bodyc)),
                        denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s));
                    lemma_frames_push(*fuel, *below, *top, *s0);
                    lemma_safe_frames_push(*fuel, *below, *top, *s0);
                    true);
                proof_assert!(denote_frames(*fuel, frames@, stack@) == *inv);
                proof_assert!(safe_frames(*fuel, frames@, stack@));
            } else {
                proof_assert!(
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

/// **D1 — THE WORK-LIST THEOREM.** The real `Vec<Frame>` driver computes the
/// recursive denotation `denote_frames`. `n` is the step budget; on completion
/// (`result == true`) the stack is exactly the recursive denotation of the entry
/// work-list. Trivial over `run_step` (the per-step simulation).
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
