//! **Work-list `EXEC` with an isolated sub-stack — real driver (frame #11, `AfterExec`).**
//!
//! `EXEC` runs a lambda popped from the stack on a **fresh single-element sub-stack
//! `[arg]`** (NOT the caller stack), then `AfterExec` pops that sub-stack and pushes
//! its single result onto the caller. This is the faithful EXEC the audit flagged as
//! simplified in `fuelcorrect` — modelling it requires a **stack-of-stacks**:
//! production's `Vec<IStack>`. Here the state is `Seq<Seq<Value>>` (top sub-stack =
//! last). Proven `run ≡ denote_frames`.
//!
//! `denote` over `Task = Run(Code) | ExecAfter` (`ExecAfter` = pop the finished
//! sub-stack, push its result onto the new top). The `Stacks` operations (push/pop
//! value on the top sub-stack, push/pop sub-stack) are a small `#[trusted]` boundary
//! (nested-`Vec` mutation, unspecced in creusot-std); the work-list simulation over
//! them is proven non-trusted.

use creusot_std::prelude::*;

pub enum Value { Int(i64), Lam(Box<Code>) }
pub enum Instr { Push(Value), Exec }
pub enum Code { Halt, Op(Instr, Box<Code>) }

pub enum Task { Run(Code), ExecAfter }

/// Top sub-stack (= last) and replacing it.
#[logic]
pub fn top_of(stks: Seq<Seq<Value>>) -> Seq<Value> { pearlite! { stks[stks.len() - 1] } }
#[logic]
pub fn set_top(stks: Seq<Seq<Value>>, s: Seq<Value>) -> Seq<Seq<Value>> {
    pearlite! { stks.subsequence(0, stks.len() - 1).push_back(s) }
}

#[logic]
#[variant(fuel)]
pub fn denote(fuel: Int, task: Task, stks: Seq<Seq<Value>>) -> Seq<Seq<Value>> {
    pearlite! {
        if fuel <= 0 { stks }
        else {
            match task {
                // pop the finished sub-stack, push its result onto the new top.
                Task::ExecAfter => {
                    if stks.len() >= 2 && top_of(stks).len() >= 1 {
                        let r = top_of(stks)[top_of(stks).len() - 1];
                        let popped = stks.subsequence(0, stks.len() - 1);
                        set_top(popped, top_of(popped).push_back(r))
                    } else { stks }
                }
                Task::Run(code) => match code {
                    Code::Halt => stks,
                    Code::Op(instr, rest) => {
                        let stks1 = match instr {
                            Instr::Push(v) => set_top(stks, top_of(stks).push_back(v)),
                            Instr::Exec => {
                                let t = top_of(stks);
                                if t.len() >= 2 {
                                    match t[t.len() - 2] {
                                        Value::Lam(body) => {
                                            let arg = t[t.len() - 1];
                                            let caller = set_top(stks, t.subsequence(0, t.len() - 2));
                                            let withsub = caller.push_back(Seq::singleton(arg));
                                            denote(fuel - 1, Task::ExecAfter,
                                                   denote(fuel - 1, Task::Run(*body), withsub))
                                        }
                                        _ => stks,
                                    }
                                } else { stks }
                            }
                        };
                        denote(fuel - 1, Task::Run(*rest), stks1)
                    }
                }
            }
        }
    }
}

#[logic]
#[variant(fuel)]
pub fn safe(fuel: Int, task: Task, stks: Seq<Seq<Value>>) -> bool {
    pearlite! {
        if fuel <= 0 { false }
        else {
            match task {
                Task::ExecAfter => stks.len() >= 2 && top_of(stks).len() >= 1,
                Task::Run(code) => match code {
                    Code::Halt => true,
                    Code::Op(instr, rest) => match instr {
                        Instr::Push(v) => stks.len() >= 1 && safe(fuel - 1, Task::Run(*rest), set_top(stks, top_of(stks).push_back(v))),
                        Instr::Exec =>
                            stks.len() >= 1 && top_of(stks).len() >= 2
                            && match top_of(stks)[top_of(stks).len() - 2] {
                                Value::Lam(body) => {
                                    let t = top_of(stks);
                                    let arg = t[t.len() - 1];
                                    let caller = set_top(stks, t.subsequence(0, t.len() - 2));
                                    let withsub = caller.push_back(Seq::singleton(arg));
                                    safe(fuel - 1, Task::Run(*body), withsub)
                                    && safe(fuel - 1, Task::ExecAfter, denote(fuel - 1, Task::Run(*body), withsub))
                                    && safe(fuel - 1, Task::Run(*rest),
                                            denote(fuel - 1, Task::ExecAfter, denote(fuel - 1, Task::Run(*body), withsub)))
                                }
                                _ => false,
                            },
                    }
                }
            }
        }
    }
}

/// **Fuel monotonicity of `denote`** (over `Task`).
#[logic]
#[variant(fuel)]
#[requires(safe(fuel, task, stks))]
#[requires(fuel <= fuel2)]
#[ensures(denote(fuel2, task, stks) == denote(fuel, task, stks))]
pub fn lemma_mono(fuel: Int, fuel2: Int, task: Task, stks: Seq<Seq<Value>>) {
    pearlite! {
        if fuel <= 0 { () }
        else {
            match task {
                Task::ExecAfter => (),
                Task::Run(code) => match code {
                    Code::Halt => (),
                    Code::Op(instr, rest) => match instr {
                        Instr::Push(v) => { lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), set_top(stks, top_of(stks).push_back(v))); }
                        Instr::Exec => {
                            if top_of(stks).len() >= 2 {
                                match top_of(stks)[top_of(stks).len() - 2] {
                                    Value::Lam(body) => {
                                        let t = top_of(stks);
                                        let arg = t[t.len() - 1];
                                        let caller = set_top(stks, t.subsequence(0, t.len() - 2));
                                        let withsub = caller.push_back(Seq::singleton(arg));
                                        lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*body), withsub);
                                        let d = denote(fuel - 1, Task::Run(*body), withsub);
                                        lemma_mono(fuel - 1, fuel2 - 1, Task::ExecAfter, d);
                                        let stks1 = denote(fuel - 1, Task::ExecAfter, d);
                                        lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), stks1);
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
#[requires(safe(fuel, task, stks))]
#[requires(fuel <= fuel2)]
#[ensures(safe(fuel2, task, stks))]
pub fn lemma_safe_mono(fuel: Int, fuel2: Int, task: Task, stks: Seq<Seq<Value>>) {
    pearlite! {
        if fuel <= 0 { () }
        else {
            match task {
                Task::ExecAfter => (),
                Task::Run(code) => match code {
                    Code::Halt => (),
                    Code::Op(instr, rest) => match instr {
                        Instr::Push(v) => { lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), set_top(stks, top_of(stks).push_back(v))); }
                        Instr::Exec => {
                            if top_of(stks).len() >= 2 {
                                match top_of(stks)[top_of(stks).len() - 2] {
                                    Value::Lam(body) => {
                                        let t = top_of(stks);
                                        let arg = t[t.len() - 1];
                                        let caller = set_top(stks, t.subsequence(0, t.len() - 2));
                                        let withsub = caller.push_back(Seq::singleton(arg));
                                        lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(*body), withsub);
                                        lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*body), withsub);
                                        let d = denote(fuel - 1, Task::Run(*body), withsub);
                                        lemma_safe_mono(fuel - 1, fuel2 - 1, Task::ExecAfter, d);
                                        lemma_mono(fuel - 1, fuel2 - 1, Task::ExecAfter, d);
                                        let stks1 = denote(fuel - 1, Task::ExecAfter, d);
                                        lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), stks1);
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

pub enum Frame { Run(Box<Code>), AfterExecFrame }

#[logic]
pub fn denote_frame(fuel: Int, f: Frame, stks: Seq<Seq<Value>>) -> Seq<Seq<Value>> {
    pearlite! { match f {
        Frame::Run(c) => denote(fuel, Task::Run(*c), stks),
        Frame::AfterExecFrame => denote(fuel, Task::ExecAfter, stks),
    } }
}

#[logic]
#[variant(frames.len())]
pub fn denote_frames(fuel: Int, frames: Seq<Frame>, stks: Seq<Seq<Value>>) -> Seq<Seq<Value>> {
    pearlite! {
        if frames.len() == 0 { stks }
        else { denote_frames(fuel, frames.subsequence(0, frames.len() - 1),
                             denote_frame(fuel, frames[frames.len() - 1], stks)) }
    }
}

#[logic]
pub fn safe_frame(fuel: Int, f: Frame, stks: Seq<Seq<Value>>) -> bool {
    pearlite! { match f {
        Frame::Run(c) => safe(fuel, Task::Run(*c), stks),
        Frame::AfterExecFrame => safe(fuel, Task::ExecAfter, stks),
    } }
}

#[logic]
#[variant(frames.len())]
pub fn safe_frames(fuel: Int, frames: Seq<Frame>, stks: Seq<Seq<Value>>) -> bool {
    pearlite! {
        if frames.len() == 0 { true }
        else { safe_frame(fuel, frames[frames.len() - 1], stks)
              && safe_frames(fuel, frames.subsequence(0, frames.len() - 1),
                             denote_frame(fuel, frames[frames.len() - 1], stks)) }
    }
}

#[logic]
#[ensures(denote_frames(fuel, frames.push_back(f), stks)
          == denote_frames(fuel, frames, denote_frame(fuel, f, stks)))]
pub fn lemma_frames_push(fuel: Int, frames: Seq<Frame>, f: Frame, stks: Seq<Seq<Value>>) {
    pearlite! {
        let pushed = frames.push_back(f);
        proof_assert!(pushed.len() == frames.len() + 1);
        proof_assert!(pushed[pushed.len() - 1] == f);
        proof_assert!(pushed.subsequence(0, pushed.len() - 1).ext_eq(frames));
    }
}

#[logic]
#[ensures(safe_frames(fuel, frames.push_back(f), stks)
          == (safe_frame(fuel, f, stks) && safe_frames(fuel, frames, denote_frame(fuel, f, stks))))]
pub fn lemma_safe_frames_push(fuel: Int, frames: Seq<Frame>, f: Frame, stks: Seq<Seq<Value>>) {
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
#[requires(stks.len() >= 1)]
#[requires(top_of(stks).len() >= 2)]
#[requires(top_of(stks)[top_of(stks).len() - 2] == Value::Lam(Box::new(body)))]
#[ensures(denote(fuel, Task::Run(Code::Op(Instr::Exec, Box::new(rest))), stks)
          == denote(fuel - 1, Task::Run(rest),
                 denote(fuel - 1, Task::ExecAfter,
                     denote(fuel - 1, Task::Run(body),
                         set_top(stks, top_of(stks).subsequence(0, top_of(stks).len() - 2))
                             .push_back(Seq::singleton(top_of(stks)[top_of(stks).len() - 1]))))))]
pub fn lemma_exec(fuel: Int, body: Code, rest: Code, stks: Seq<Seq<Value>>) {}

#[logic]
#[requires(fuel >= 1)]
#[requires(stks.len() >= 2)]
#[requires(top_of(stks).len() >= 1)]
#[ensures(denote(fuel, Task::ExecAfter, stks)
          == set_top(stks.subsequence(0, stks.len() - 1),
                 top_of(stks.subsequence(0, stks.len() - 1)).push_back(top_of(stks)[top_of(stks).len() - 1])))]
pub fn lemma_execafter(fuel: Int, stks: Seq<Seq<Value>>) {}

/// **Algebra of `top_of`/`set_top`.** `set_top` snocs `s` onto the prefix
/// `stks[0..len-1]`, so it preserves length and its top is `s`
/// (`top_of ∘ set_top = id`), and it indexes the prefix unchanged below the top;
/// composing two `set_top`s collapses to the outer one (the inner snoc is dropped
/// by the outer prefix). The SMT does not derive these from the
/// `subsequence`/`push_back` builtins without an `ext_eq` nudge.
#[logic]
#[requires(stks.len() >= 1)]
#[ensures(set_top(stks, s).len() == stks.len())]
#[ensures(top_of(set_top(stks, s)) == s)]
#[ensures(set_top(set_top(stks, s), s2) == set_top(stks, s2))]
pub fn lemma_set_top(stks: Seq<Seq<Value>>, s: Seq<Value>, s2: Seq<Value>) {
    pearlite! {
        proof_assert!(set_top(set_top(stks, s), s2).ext_eq(set_top(stks, s2)));
    }
}

/// **Lambda recovery after the argument pop, fully self-contained.**
/// `sa` is the argument-pop post-state of `s0` (`sa == set_top(s0, top_of(s0)[0..L-1])`)
/// and the lambda `Value::Lam(Box::new(body))` is `top_of(sa)`'s last cell. Then it is
/// the second-from-top cell of the original sub-stack: `top_of(s0)[L-2]`. All the
/// `top_of`/`set_top`/`subsequence` reasoning happens here in a clean context, so the
/// EXEC arm needs only one lemma call instead of an algebra chain that times out under
/// its heavy hypothesis load. The proof uses only the lean `top_of ∘ set_top = id`
/// facet of `lemma_set_top` and the `subsequence`-index/length facts of `lemma_sub_index`.
#[logic]
#[requires(s0.len() >= 1)]
#[requires(top_of(s0).len() >= 2)]
#[requires(sa == set_top(s0, top_of(s0).subsequence(0, top_of(s0).len() - 1)))]
#[requires(top_of(sa)[top_of(sa).len() - 1] == Value::Lam(Box::new(body)))]
#[ensures(top_of(s0)[top_of(s0).len() - 2] == Value::Lam(Box::new(body)))]
pub fn lemma_lam_pos(s0: Seq<Seq<Value>>, sa: Seq<Seq<Value>>, body: Code) {
    pearlite! {
        lemma_set_top(s0,
            top_of(s0).subsequence(0, top_of(s0).len() - 1),
            top_of(s0).subsequence(0, top_of(s0).len() - 1));
        lemma_sub_index(top_of(s0));
        ()
    }
}

/// **Sub-stack prefix indexing/length.** Dropping the last cell of `t` leaves a
/// sequence of length `len-1` whose last cell is `t[len-2]`.
#[logic]
#[requires(t.len() >= 2)]
#[ensures(t.subsequence(0, t.len() - 1).len() == t.len() - 1)]
#[ensures(t.subsequence(0, t.len() - 1)[t.len() - 2] == t[t.len() - 2])]
pub fn lemma_sub_index(t: Seq<Value>) {}

/// **Nested prefix collapse.** Taking the `[0..len-2]` prefix of the `[0..len-1]`
/// prefix of `t` is the same as taking `[0..len-2]` of `t` directly. The EXEC arm
/// needs this when it drops *two* cells (lambda + argument) from the top sub-stack;
/// proving it once (with the `ext_eq` nudge) keeps the run-step VC tractable.
#[logic]
#[requires(t.len() >= 2)]
#[ensures(t.subsequence(0, t.len() - 1).subsequence(0, t.len() - 2)
          == t.subsequence(0, t.len() - 2))]
pub fn lemma_sub_sub(t: Seq<Value>) {
    pearlite! {
        proof_assert!(t.subsequence(0, t.len() - 1).subsequence(0, t.len() - 2)
                      .ext_eq(t.subsequence(0, t.len() - 2)));
    }
}

// === executable stack-of-stacks (trusted boundary: nested Vec mutation) ========

pub struct Stacks(Vec<Vec<Value>>);
impl View for Stacks {
    type ViewTy = Seq<Seq<Value>>;
    #[logic]
    fn view(self) -> Seq<Seq<Value>> { pearlite! { Seq::create(self.0@.len(), |i: Int| (self.0@)[i]@) } }
}
impl Stacks {
    #[trusted]
    #[requires(self@.len() >= 1)]
    #[ensures((^self)@ == set_top(self@, top_of(self@).push_back(v)))]
    fn push_val(&mut self, v: Value) {
        let mut t = self.0.pop().unwrap(); t.push(v); self.0.push(t);
    }
    #[trusted]
    #[requires(self@.len() >= 1 && top_of(self@).len() >= 1)]
    #[ensures(result == top_of(self@)[top_of(self@).len() - 1])]
    #[ensures((^self)@ == set_top(self@, top_of(self@).subsequence(0, top_of(self@).len() - 1)))]
    fn pop_val(&mut self) -> Value {
        let mut t = self.0.pop().unwrap(); let r = t.pop().unwrap(); self.0.push(t); r
    }
    #[trusted]
    #[ensures((^self)@ == self@.push_back(Seq::singleton(v)))]
    fn push_sub_singleton(&mut self, v: Value) {
        let mut s = Vec::new(); s.push(v); self.0.push(s);
    }
    #[trusted]
    #[requires(self@.len() >= 1 && top_of(self@).len() >= 1)]
    #[ensures(result == top_of(self@)[top_of(self@).len() - 1])]
    fn peek_top_val(&self) -> Value {
        let t = &self.0[self.0.len() - 1];
        clone_value(&t[t.len() - 1])
    }
    #[trusted]
    #[requires(self@.len() >= 1)]
    #[ensures((^self)@ == self@.subsequence(0, self@.len() - 1))]
    fn pop_sub(&mut self) {
        let _ = self.0.pop();
    }
}

#[trusted]
#[ensures(result == *c)]
fn clone_code(c: &Code) -> Code {
    match c { Code::Halt => Code::Halt, Code::Op(i, k) => Code::Op(clone_instr(i), Box::new(clone_code(k))) }
}
#[trusted]
#[ensures(result == *i)]
fn clone_instr(i: &Instr) -> Instr {
    match i { Instr::Push(v) => Instr::Push(clone_value(v)), Instr::Exec => Instr::Exec }
}
#[trusted]
#[ensures(result == *v)]
fn clone_value(v: &Value) -> Value {
    match v { Value::Int(n) => Value::Int(*n), Value::Lam(b) => Value::Lam(Box::new(clone_code(b))) }
}

/// **One work-list step**.
#[requires(frames@.len() >= 1)]
#[requires(safe_frames(*fuel, frames@, stacks@))]
#[requires(*fuel >= 1)]
#[ensures(result ==> denote_frames(*fuel, (^frames)@, (^stacks)@) == denote_frames(*fuel, frames@, stacks@))]
#[ensures(result ==> safe_frames(*fuel, (^frames)@, (^stacks)@))]
fn run_step(fuel: Snapshot<Int>, frames: &mut Vec<Frame>, stacks: &mut Stacks) -> bool {
    let inv = snapshot!(denote_frames(*fuel, frames@, stacks@));
    let below = snapshot!(frames@.subsequence(0, frames@.len() - 1));
    let top = snapshot!(frames@[frames@.len() - 1]);
    proof_assert!(frames@.ext_eq((*below).push_back(*top)));
    let fr = frames.pop().unwrap();
    proof_assert!(fr == *top);
    proof_assert!(frames@.ext_eq(*below));
    proof_assert!(safe_frame(*fuel, *top, stacks@));
    proof_assert!(safe_frames(*fuel, *below, denote_frame(*fuel, *top, stacks@)));
    match fr {
        Frame::AfterExecFrame => {
            let s0 = snapshot!(stacks@);
            let r = stacks.peek_top_val();
            stacks.pop_sub();
            stacks.push_val(r);
            let s2 = snapshot!(stacks@);
            proof_assert!(
                lemma_execafter(*fuel, *s0);
                lemma_frames_push(*fuel, *below, *top, *s0);
                lemma_safe_frames_push(*fuel, *below, *top, *s0);
                denote_frame(*fuel, *top, *s0) == *s2;
                true);
            proof_assert!(denote_frames(*fuel, frames@, stacks@) == *inv);
            proof_assert!(safe_frames(*fuel, frames@, stacks@));
            true
        }
        Frame::Run(code) => match *code {
            Code::Halt => {
                proof_assert!(lemma_frames_push(*fuel, *below, *top, stacks@); true);
                proof_assert!(lemma_safe_frames_push(*fuel, *below, *top, stacks@); true);
                proof_assert!(denote_frames(*fuel, frames@, stacks@) == *inv);
                proof_assert!(safe_frames(*fuel, frames@, stacks@));
                true
            }
            Code::Op(instr, rest) => {
                let restc = snapshot!(*rest);
                let s0 = snapshot!(stacks@);
                match instr {
                    Instr::Push(v) => {
                        let vc = snapshot!(v);
                        stacks.push_val(v);
                        frames.push(Frame::Run(rest));
                        let s1 = snapshot!(stacks@);
                        proof_assert!((*s1) == set_top(*s0, top_of(*s0).push_back(*vc)));
                        proof_assert!(lemma_mono(*fuel - 1, *fuel, Task::Run(*restc), *s1); true);
                        proof_assert!(lemma_safe_mono(*fuel - 1, *fuel, Task::Run(*restc), *s1); true);
                        proof_assert!(lemma_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)), *s1); true);
                        proof_assert!(lemma_safe_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)), *s1); true);
                        proof_assert!(lemma_frames_push(*fuel, *below, *top, *s0); true);
                        proof_assert!(lemma_safe_frames_push(*fuel, *below, *top, *s0); true);
                        proof_assert!(denote_frames(*fuel, frames@, stacks@) == *inv);
                        proof_assert!(safe_frames(*fuel, frames@, stacks@));
                        true
                    }
                    Instr::Exec => {
                        let arg = stacks.pop_val();
                        // sa = state after popping the arg: top of s0 with its last cell dropped.
                        let sa = snapshot!(stacks@);
                        let lam = stacks.pop_val();
                        match &lam { Value::Lam(_) => (), _ => return false };
                        let argc = snapshot!(arg);
                        match lam {
                            Value::Lam(body) => {
                                // Derive `bodyc` from the *same* `body` consumed here, so
                                // `lam == Value::Lam(Box::new(*bodyc))` holds definitionally.
                                let bodyc = snapshot!(*body);
                                // `top_of(sa)[last] == lam == Value::Lam(Box::new(*bodyc))`
                                // (lam pop_val post + this match) and `sa == set_top(s0,
                                // top_of(s0)[0..L-1])` (arg-pop post) are the `lemma_lam_pos`
                                // premises; the lemma yields the `lemma_exec` premise and is
                                // re-invoked at each `lemma_exec` (a lemma postcondition does
                                // not survive into a later `proof_assert!`).
                                stacks.push_sub_singleton(arg);
                                let s1 = snapshot!(stacks@);
                                // s1 == set_top(s0, top.subseq(0,len-2)).push_back([arg])
                                proof_assert!(
                                    lemma_sub_sub(top_of(*s0));
                                    top_of(*s0).subsequence(0, top_of(*s0).len() - 1)
                                        .subsequence(0, top_of(*s0).len() - 2)
                                        == top_of(*s0).subsequence(0, top_of(*s0).len() - 2));
                                proof_assert!((*s1) == set_top(*s0, top_of(*s0).subsequence(0, top_of(*s0).len() - 2)).push_back(Seq::singleton(*argc)));
                                frames.push(Frame::Run(rest));
                                frames.push(Frame::AfterExecFrame);
                                let x1 = snapshot!(frames@);
                                frames.push(Frame::Run(Box::new(clone_code(&body))));
                                // Establish the `lemma_exec` premise once (proof_assert facts
                                // persist as hypotheses for subsequent asserts in this arm).
                                proof_assert!(
                                    lemma_lam_pos(*s0, *sa, *bodyc);
                                    top_of(*s0)[top_of(*s0).len() - 2] == Value::Lam(Box::new(*bodyc)));
                                proof_assert!(
                                    lemma_exec(*fuel, *bodyc, *restc, *s0);
                                    lemma_mono(*fuel - 1, *fuel, Task::Run(*bodyc), *s1);
                                    lemma_mono(*fuel - 1, *fuel, Task::ExecAfter, denote(*fuel - 1, Task::Run(*bodyc), *s1));
                                    lemma_mono(*fuel - 1, *fuel, Task::Run(*restc),
                                               denote(*fuel - 1, Task::ExecAfter, denote(*fuel - 1, Task::Run(*bodyc), *s1)));
                                    true);
                                proof_assert!(
                                    lemma_exec(*fuel, *bodyc, *restc, *s0);
                                    lemma_safe_mono(*fuel - 1, *fuel, Task::Run(*bodyc), *s1);
                                    lemma_safe_mono(*fuel - 1, *fuel, Task::ExecAfter, denote(*fuel - 1, Task::Run(*bodyc), *s1));
                                    lemma_safe_mono(*fuel - 1, *fuel, Task::Run(*restc),
                                               denote(*fuel - 1, Task::ExecAfter, denote(*fuel - 1, Task::Run(*bodyc), *s1)));
                                    true);
                                proof_assert!(
                                    lemma_frames_push(*fuel, *x1, Frame::Run(Box::new(*bodyc)), *s1);
                                    lemma_safe_frames_push(*fuel, *x1, Frame::Run(Box::new(*bodyc)), *s1);
                                    lemma_frames_push(*fuel, (*below).push_back(Frame::Run(Box::new(*restc))),
                                        Frame::AfterExecFrame, denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1));
                                    lemma_safe_frames_push(*fuel, (*below).push_back(Frame::Run(Box::new(*restc))),
                                        Frame::AfterExecFrame, denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1));
                                    lemma_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)),
                                        denote_frame(*fuel, Frame::AfterExecFrame,
                                            denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1)));
                                    lemma_safe_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)),
                                        denote_frame(*fuel, Frame::AfterExecFrame,
                                            denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1)));
                                    lemma_frames_push(*fuel, *below, *top, *s0);
                                    lemma_safe_frames_push(*fuel, *below, *top, *s0);
                                    true);
                                // Stage the denote congruence over `below` explicitly: the
                                // `lemma_frames_push` facts (persisted from the block above)
                                // give each step, and `denote_frames` is congruent in its
                                // state argument. Done in stages so the final equality is a
                                // pure substitution rather than one large unfolding (which
                                // times out under the accumulated context).
                                let d3 = snapshot!(
                                    denote_frame(*fuel, Frame::Run(Box::new(*restc)),
                                        denote_frame(*fuel, Frame::AfterExecFrame,
                                            denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1))));
                                proof_assert!(denote_frames(*fuel, frames@, stacks@)
                                    == denote_frames(*fuel, *below, *d3));
                                proof_assert!(*d3 == denote_frame(*fuel, *top, *s0));
                                proof_assert!(*inv == denote_frames(*fuel, *below, denote_frame(*fuel, *top, *s0)));
                                proof_assert!(denote_frames(*fuel, frames@, stacks@) == *inv);
                                proof_assert!(safe_frames(*fuel, frames@, stacks@));
                                true
                            }
                            _ => false,
                        }
                    }
                }
            }
        }
    }
}

/// **THE WORK-LIST THEOREM (EXEC with isolated sub-stack).**
#[variant(n)]
#[requires(safe_frames(*fuel, frames@, stacks@))]
#[requires(*fuel >= 1)]
#[ensures(result ==> (^stacks)@ == denote_frames(*fuel, frames@, stacks@) && (^frames)@.len() == 0)]
pub fn run(n: usize, fuel: Snapshot<Int>, frames: &mut Vec<Frame>, stacks: &mut Stacks) -> bool {
    if frames.len() == 0 {
        proof_assert!(denote_frames(*fuel, frames@, stacks@) == stacks@);
        return true;
    }
    if n == 0 { return false; }
    let inv = snapshot!(denote_frames(*fuel, frames@, stacks@));
    if !run_step(fuel, frames, stacks) { return false; }
    proof_assert!(denote_frames(*fuel, frames@, stacks@) == *inv);
    run(n - 1, fuel, frames, stacks)
}
