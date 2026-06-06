//! **Trampoline ≡ recursive denotation — PROVEN.** De-risk of MIR's defunctionalized
//! driver (`run_interp_driver` + `InterpFrame` work-list): the frame machine `run`
//! computes the Octez-anchored recursive denotation `denote_code`, for `PUSH`+`DIP`.
//!
//! The hard simulation assembly is isolated in the helper `dip_step` (a small VC);
//! `run`'s `DIP` arm discharges its precondition and bridges the popped frame to the
//! reconstructed dip frame via the match fact (no `Box` transparency). Theorem
//! independently audited TRUE; structure validated green, then ported here.
//!
//! This is the spike that genuinely runs a real `Vec<Frame>` work-list (the
//! defunctionalised driver), so it de-risks the *work-list mechanism* itself — the
//! iteration spikes (LOOP/LOOP_LEFT/ITER) prove only the recursive semantics.
//!
//! SCOPE NOTE (drift audit D3): `Instr::Dip` carries no height — this models **DIP-1**
//! only (`dip_step` does a single `stack.pop()`, `denote_code` protects exactly the
//! top element). `DIP n` (n≠1), and in particular the multi-element
//! `split_off(n)`/`append` order-preservation of production, is **not** verified here.

use creusot_std::prelude::*;

pub enum Value { Int(i64), Bool(bool) }
pub enum Instr { Push(Value), Dip(Box<Code>) }
pub enum Code { Halt, Op(Instr, Box<Code>) }
pub enum Frame { Run(Box<Code>), AfterDip(Value) }
pub enum Error { OutOfFuel, StackOob }

#[logic]
pub fn denote_code(code: Code, stk: Seq<Value>) -> Seq<Value> {
    pearlite! {
        match code {
            Code::Halt => stk,
            Code::Op(instr, k) => {
                let stk1 = match instr {
                    Instr::Push(v) => stk.push_back(v),
                    Instr::Dip(body) => {
                        if stk.len() >= 1 {
                            denote_code(*body, stk.subsequence(0, stk.len() - 1)).push_back(stk[stk.len() - 1])
                        } else { stk }
                    }
                };
                denote_code(*k, stk1)
            }
        }
    }
}
#[logic]
pub fn safe_code(code: Code, stk: Seq<Value>) -> bool {
    pearlite! {
        match code {
            Code::Halt => true,
            Code::Op(instr, k) => match instr {
                Instr::Push(v) => safe_code(*k, stk.push_back(v)),
                Instr::Dip(body) =>
                    stk.len() >= 1
                    && safe_code(*body, stk.subsequence(0, stk.len() - 1))
                    && safe_code(*k, denote_code(*body, stk.subsequence(0, stk.len() - 1)).push_back(stk[stk.len() - 1])),
            }
        }
    }
}
#[logic]
pub fn denote_frame(f: Frame, stk: Seq<Value>) -> Seq<Value> {
    pearlite! { match f { Frame::Run(code) => denote_code(*code, stk), Frame::AfterDip(v) => stk.push_back(v) } }
}
#[logic]
pub fn safe_frame(f: Frame, stk: Seq<Value>) -> bool {
    pearlite! { match f { Frame::Run(code) => safe_code(*code, stk), Frame::AfterDip(_) => true } }
}
#[logic]
#[variant(frames.len())]
pub fn denote_frames(frames: Seq<Frame>, stk: Seq<Value>) -> Seq<Value> {
    pearlite! {
        if frames.len() == 0 { stk }
        else { denote_frames(frames.subsequence(0, frames.len() - 1), denote_frame(frames[frames.len() - 1], stk)) }
    }
}
#[logic]
#[variant(frames.len())]
pub fn safe_frames(frames: Seq<Frame>, stk: Seq<Value>) -> bool {
    pearlite! {
        if frames.len() == 0 { true }
        else { safe_frame(frames[frames.len() - 1], stk) && safe_frames(frames.subsequence(0, frames.len() - 1), denote_frame(frames[frames.len() - 1], stk)) }
    }
}

#[logic]
#[ensures(denote_frames(frames.push_back(f), stk) == denote_frames(frames, denote_frame(f, stk)))]
pub fn lemma_denote_frames_push(frames: Seq<Frame>, f: Frame, stk: Seq<Value>) {}

#[logic]
#[ensures(safe_frames(frames.push_back(f), stk) == (safe_frame(f, stk) && safe_frames(frames, denote_frame(f, stk))))]
pub fn lemma_safe_frames_push(frames: Seq<Frame>, f: Frame, stk: Seq<Value>) {
    pearlite! {
        proof_assert!((frames.push_back(f)).len() == frames.len() + 1);
        proof_assert!((frames.push_back(f)).subsequence(0, frames.len()).ext_eq(frames));
        proof_assert!((frames.push_back(f))[frames.len()] == f);
    }
}

/// `denote_frame(Run(Box::new(Op(Dip(body),k))), stk1.push_back(x))` == 3-frame expansion.
#[logic]
#[ensures(
    denote_frame(Frame::Run(Box::new(Code::Op(Instr::Dip(body), k))), stk1.push_back(x))
    == denote_frame(Frame::Run(k), denote_frame(Frame::AfterDip(x), denote_frame(Frame::Run(body), stk1))))]
pub fn lemma_dip_unfold(body: Box<Code>, k: Box<Code>, x: Value, stk1: Seq<Value>) {
    pearlite! {
        let s = stk1.push_back(x);
        proof_assert!(s.len() == stk1.len() + 1);
        proof_assert!(s.subsequence(0, s.len() - 1).ext_eq(stk1));
        proof_assert!(s[s.len() - 1] == x);
    }
}

/// Assemble: old 1-frame config == new 3-frame config, given the isolated step.
#[logic]
#[requires(denote_frame(popped, old_stack) == denote_frame(fk, denote_frame(fad, denote_frame(fb, stk1))))]
#[ensures(denote_frames(tail.push_back(popped), old_stack)
    == denote_frames(tail.push_back(fk).push_back(fad).push_back(fb), stk1))]
pub fn lemma_goal1(tail: Seq<Frame>, popped: Frame, fk: Frame, fad: Frame, fb: Frame, old_stack: Seq<Value>, stk1: Seq<Value>) {
    pearlite! {
        proof_assert!(lemma_denote_frames_push(tail, popped, old_stack); true);
        proof_assert!(lemma_denote_frames_push(tail.push_back(fk).push_back(fad), fb, stk1); true);
        proof_assert!(lemma_denote_frames_push(tail.push_back(fk), fad, denote_frame(fb, stk1)); true);
        proof_assert!(lemma_denote_frames_push(tail, fk, denote_frame(fad, denote_frame(fb, stk1))); true);
    }
}

pub struct Stack(Vec<Value>);
impl View for Stack {
    type ViewTy = Seq<Value>;
    #[logic] fn view(self) -> Seq<Value> { pearlite! { self.0@ } }
}
impl Stack {
    #[requires(self@.len() > 0)]
    #[ensures(result == self@[self@.len() - 1])]
    #[ensures(self@ == (^self)@.push_back(result))]
    fn pop(&mut self) -> Value { self.0.pop().unwrap() }
}

/// THE EXTRACTED DIP STEP — isolated, small VC. Owns body/k (reconstructs the dip
/// frame; no popped-frame matching). Proves the simulation + safety for `run`.
#[requires(stack@.len() >= 1)]
#[requires(safe_frames(frames@.push_back(Frame::Run(Box::new(Code::Op(Instr::Dip(body), k)))), stack@))]
#[ensures(denote_frames((^frames)@, (^stack)@)
    == denote_frames(frames@.push_back(Frame::Run(Box::new(Code::Op(Instr::Dip(body), k)))), stack@))]
#[ensures(safe_frames((^frames)@, (^stack)@))]
pub fn dip_step(frames: &mut Vec<Frame>, stack: &mut Stack, body: Box<Code>, k: Box<Code>) {
    let tail = snapshot!(frames@);
    let old_stack = snapshot!(stack@);
    let body_s = snapshot!(body);
    let k_s = snapshot!(k);
    let dipframe = snapshot!(Frame::Run(Box::new(Code::Op(Instr::Dip(*body_s), *k_s))));
    let x = stack.pop();
    let sx = snapshot!(x);
    let stk1 = snapshot!(stack@);

    frames.push(Frame::Run(k));
    let after_k = snapshot!(frames@);
    let fk = snapshot!(Frame::Run(*k_s));
    frames.push(Frame::AfterDip(x));
    let after_ad = snapshot!(frames@);
    let fad = snapshot!(Frame::AfterDip(*sx));
    frames.push(Frame::Run(body));
    let fb = snapshot!(Frame::Run(*body_s));

    proof_assert!((*old_stack).ext_eq((*stk1).push_back(*sx)));
    proof_assert!(frames@.ext_eq((*tail).push_back(*fk).push_back(*fad).push_back(*fb)));
    proof_assert!(stack@ == *stk1);

    // GOAL 1
    proof_assert!(
        lemma_dip_unfold(*body_s, *k_s, *sx, *stk1);
        denote_frame(*dipframe, (*stk1).push_back(*sx))
            == denote_frame(*fk, denote_frame(*fad, denote_frame(*fb, *stk1)))
    );
    proof_assert!(
        lemma_goal1(*tail, *dipframe, *fk, *fad, *fb, (*stk1).push_back(*sx), *stk1);
        denote_frames((*tail).push_back(*dipframe), (*stk1).push_back(*sx))
            == denote_frames((*tail).push_back(*fk).push_back(*fad).push_back(*fb), *stk1)
    );
    proof_assert!(denote_frames(frames@, stack@)
        == denote_frames((*tail).push_back(*dipframe), *old_stack));

    // GOAL 2
    proof_assert!(
        lemma_safe_frames_push(*tail, *dipframe, *old_stack);
        lemma_safe_frames_push(*after_ad, *fb, *stk1);
        lemma_safe_frames_push(*after_k, *fad, denote_frame(*fb, *stk1));
        lemma_safe_frames_push(*tail, *fk, denote_frame(*fad, denote_frame(*fb, *stk1)));
        safe_frames(frames@, stack@)
    );
}

impl Stack {
    #[ensures((^self)@ == self@.push_back(v))]
    fn push(&mut self, v: Value) { self.0.push(v); }
    #[ensures(result@ == self@.len())]
    fn len(&self) -> usize { self.0.len() }
}

#[ensures(match result {
    Some(f) => frames@.len() > 0 && f == frames@[frames@.len() - 1]
        && (^frames)@ == frames@.subsequence(0, frames@.len() - 1),
    None => frames@.len() == 0 && (^frames)@ == frames@,
})]
fn pop_frame(frames: &mut Vec<Frame>) -> Option<Frame> { frames.pop() }

#[requires(safe_frames(frames@, stack@))]
#[ensures(match result { Ok(()) => (^stack)@ == denote_frames(frames@, stack@), Err(_) => true })]
pub fn run(fuel: usize, frames: &mut Vec<Frame>, stack: &mut Stack) -> Result<(), Error> {
    if fuel == 0 { return Err(Error::OutOfFuel); }
    let old_frames = snapshot!(frames@);
    let old_stack = snapshot!(stack@);
    match pop_frame(frames) {
        None => Ok(()),
        Some(Frame::AfterDip(v)) => {
            stack.push(v);
            proof_assert!(denote_frames(*old_frames, *old_stack) == denote_frames(frames@, stack@));
            proof_assert!(safe_frames(frames@, stack@));
            run(fuel - 1, frames, stack)
        }
        Some(Frame::Run(code)) => {
            let codebox = snapshot!(code);
            match *code {
                Code::Halt => {
                    proof_assert!(denote_frames(*old_frames, *old_stack) == denote_frames(frames@, stack@));
                    proof_assert!(safe_frames(frames@, stack@));
                    run(fuel - 1, frames, stack)
                }
                Code::Op(instr, k) => match instr {
                    Instr::Push(v) => {
                        frames.push(Frame::Run(k));
                        stack.push(v);
                        proof_assert!(denote_frames(*old_frames, *old_stack) == denote_frames(frames@, stack@));
                        proof_assert!(safe_frames(frames@, stack@));
                        run(fuel - 1, frames, stack)
                    }
                    Instr::Dip(body) => {
                        if stack.len() == 0 { return Err(Error::StackOob); }
                        let body_s = snapshot!(body);
                        let k_s = snapshot!(k);
                        let popped = snapshot!((*old_frames)[(*old_frames).len() - 1]);
                        let tail = snapshot!(frames@);
                        let dipframe = snapshot!(Frame::Run(Box::new(Code::Op(Instr::Dip(*body_s), *k_s))));
                        // match fact + popped == Run(codebox) == dipframe (denote/safe-wise)
                        proof_assert!(**codebox == Code::Op(Instr::Dip(*body_s), *k_s));
                        proof_assert!(*popped == Frame::Run(*codebox));
                        proof_assert!(denote_frame(*popped, *old_stack) == denote_frame(*dipframe, *old_stack));
                        proof_assert!(safe_frame(*popped, *old_stack) == safe_frame(*dipframe, *old_stack));
                        proof_assert!((*old_frames).ext_eq((*tail).push_back(*popped)));
                        // dip_step precondition: safe_frames(tail.push_back(dipframe), old_stack)
                        proof_assert!(
                            lemma_safe_frames_push(*tail, *popped, *old_stack);
                            lemma_safe_frames_push(*tail, *dipframe, *old_stack);
                            safe_frames((*tail).push_back(*dipframe), stack@)
                        );
                        dip_step(frames, stack, body, k);
                        // dip_step ensures: denote_frames(frames@,stack@) == denote_frames(tail.push_back(dipframe), old_stack)
                        proof_assert!(
                            lemma_denote_frames_push(*tail, *popped, *old_stack);
                            lemma_denote_frames_push(*tail, *dipframe, *old_stack);
                            denote_frames(*old_frames, *old_stack) == denote_frames(frames@, stack@)
                        );
                        proof_assert!(safe_frames(frames@, stack@));
                        run(fuel - 1, frames, stack)
                    }
                }
            }
        }
    }
}

/// **The de-risk theorem:** the frame machine computes exactly the recursive denotation.
#[requires(safe_code(*code, stack@))]
#[ensures(match result { Ok(()) => (^stack)@ == denote_code(*code, stack@), Err(_) => true })]
pub fn interpret(fuel: usize, code: &Code, stack: &mut Stack) -> Result<(), Error> {
    let mut frames: Vec<Frame> = Vec::new();
    frames.push(Frame::Run(Box::new(clone_code(code))));
    proof_assert!(denote_frames(frames@, stack@) == denote_code(*code, stack@));
    proof_assert!(safe_frames(frames@, stack@));
    run(fuel, &mut frames, stack)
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
        Instr::Dip(b) => Instr::Dip(Box::new(clone_code(b))),
    }
}
