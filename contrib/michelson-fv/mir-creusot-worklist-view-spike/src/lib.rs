//! **Work-list `VIEW` with context save/restore — real driver (frame #12, `AfterView`).**
//!
//! `VIEW` runs a view's code with the **callee's context** (self_address, sender,
//! amount, balance), then `AfterView` **restores the caller's saved context**. The
//! `AfterView` frame carries the saved context. This is the LAST `InterpFrame` variant —
//! a post-process frame (like `MapOptionAfter`) whose effect is to restore state, over a
//! state that pairs the value stack with a **context**.
//!
//! State = `(Seq<Value>, Int)` = (stack, context). The 4 production fields
//! (self_address/sender/amount/balance) are bundled as one `Int` here — the save/restore
//! mechanism is identical for a bundle of any width. `denote` over `Task = Run(Code) |
//! AfterView(Int saved)`. Proven `run ≡ denote_frames`.

use creusot_std::prelude::*;

pub enum Value { Int(i64), Bool(bool) }
/// `View(body, new_ctx)`: run `body` with context `new_ctx`, then restore.
pub enum Instr { Push(Value), View(Box<Code>, i64) }
pub enum Code { Halt, Op(Instr, Box<Code>) }

/// `Task` is logic-only (the executable uses `Frame`). `AfterView` carries the saved
/// context as the mathematical `Int` (the state's ctx component).
pub enum Task { Run(Code), AfterView(Int) }

#[logic]
#[variant(fuel)]
pub fn denote(fuel: Int, task: Task, st: (Seq<Value>, Int)) -> (Seq<Value>, Int) {
    pearlite! {
        if fuel <= 0 { st }
        else {
            match task {
                // restore the saved context; stack unchanged.
                Task::AfterView(saved) => (st.0, saved),
                Task::Run(code) => match code {
                    Code::Halt => st,
                    Code::Op(instr, rest) => {
                        let st1 = match instr {
                            Instr::Push(v) => (st.0.push_back(v), st.1),
                            Instr::View(body, newctx) => {
                                // save current ctx (st.1), run body with newctx, then restore.
                                let after_body = denote(fuel - 1, Task::Run(*body), (st.0, newctx@));
                                denote(fuel - 1, Task::AfterView(st.1), after_body)
                            }
                        };
                        denote(fuel - 1, Task::Run(*rest), st1)
                    }
                }
            }
        }
    }
}

#[logic]
#[variant(fuel)]
pub fn safe(fuel: Int, task: Task, st: (Seq<Value>, Int)) -> bool {
    pearlite! {
        if fuel <= 0 { false }
        else {
            match task {
                Task::AfterView(_) => true,
                Task::Run(code) => match code {
                    Code::Halt => true,
                    Code::Op(instr, rest) => match instr {
                        Instr::Push(v) => safe(fuel - 1, Task::Run(*rest), (st.0.push_back(v), st.1)),
                        Instr::View(body, newctx) => {
                            let after_body = denote(fuel - 1, Task::Run(*body), (st.0, newctx@));
                            safe(fuel - 1, Task::Run(*body), (st.0, newctx@))
                            && safe(fuel - 1, Task::AfterView(st.1), after_body)
                            && safe(fuel - 1, Task::Run(*rest),
                                    denote(fuel - 1, Task::AfterView(st.1), after_body))
                        }
                    }
                }
            }
        }
    }
}

/// **Fuel monotonicity of `denote`**.
#[logic]
#[variant(fuel)]
#[requires(safe(fuel, task, st))]
#[requires(fuel <= fuel2)]
#[ensures(denote(fuel2, task, st) == denote(fuel, task, st))]
pub fn lemma_mono(fuel: Int, fuel2: Int, task: Task, st: (Seq<Value>, Int)) {
    pearlite! {
        if fuel <= 0 { () }
        else {
            match task {
                Task::AfterView(_) => (),
                Task::Run(code) => match code {
                    Code::Halt => (),
                    Code::Op(instr, rest) => match instr {
                        Instr::Push(v) => { lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), (st.0.push_back(v), st.1)); }
                        Instr::View(body, newctx) => {
                            lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*body), (st.0, newctx@));
                            let d = denote(fuel - 1, Task::Run(*body), (st.0, newctx@));
                            lemma_mono(fuel - 1, fuel2 - 1, Task::AfterView(st.1), d);
                            let st1 = denote(fuel - 1, Task::AfterView(st.1), d);
                            lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), st1);
                        }
                    }
                }
            }
        }
    }
}

/// **Fuel monotonicity of `safe`**.
#[logic]
#[variant(fuel)]
#[requires(safe(fuel, task, st))]
#[requires(fuel <= fuel2)]
#[ensures(safe(fuel2, task, st))]
pub fn lemma_safe_mono(fuel: Int, fuel2: Int, task: Task, st: (Seq<Value>, Int)) {
    pearlite! {
        if fuel <= 0 { () }
        else {
            match task {
                Task::AfterView(_) => (),
                Task::Run(code) => match code {
                    Code::Halt => (),
                    Code::Op(instr, rest) => match instr {
                        Instr::Push(v) => { lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), (st.0.push_back(v), st.1)); }
                        Instr::View(body, newctx) => {
                            lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(*body), (st.0, newctx@));
                            lemma_mono(fuel - 1, fuel2 - 1, Task::Run(*body), (st.0, newctx@));
                            let d = denote(fuel - 1, Task::Run(*body), (st.0, newctx@));
                            lemma_safe_mono(fuel - 1, fuel2 - 1, Task::AfterView(st.1), d);
                            lemma_mono(fuel - 1, fuel2 - 1, Task::AfterView(st.1), d);
                            let st1 = denote(fuel - 1, Task::AfterView(st.1), d);
                            lemma_safe_mono(fuel - 1, fuel2 - 1, Task::Run(*rest), st1);
                        }
                    }
                }
            }
        }
    }
}

// === the real work-list ========================================================

/// `Run` = `NextInstr`; `AfterViewFrame(saved)` = `InterpFrame::AfterView` (restore context).
/// Carries the saved ctx as a runtime `i64`; `denote_frame` reads its model `saved@`.
pub enum Frame { Run(Box<Code>), AfterViewFrame(i64) }

#[logic]
pub fn denote_frame(fuel: Int, f: Frame, st: (Seq<Value>, Int)) -> (Seq<Value>, Int) {
    pearlite! { match f {
        Frame::Run(c) => denote(fuel, Task::Run(*c), st),
        Frame::AfterViewFrame(saved) => denote(fuel, Task::AfterView(saved@), st),
    } }
}

#[logic]
#[variant(frames.len())]
pub fn denote_frames(fuel: Int, frames: Seq<Frame>, st: (Seq<Value>, Int)) -> (Seq<Value>, Int) {
    pearlite! {
        if frames.len() == 0 { st }
        else { denote_frames(fuel, frames.subsequence(0, frames.len() - 1),
                             denote_frame(fuel, frames[frames.len() - 1], st)) }
    }
}

#[logic]
pub fn safe_frame(fuel: Int, f: Frame, st: (Seq<Value>, Int)) -> bool {
    pearlite! { match f {
        Frame::Run(c) => safe(fuel, Task::Run(*c), st),
        Frame::AfterViewFrame(saved) => safe(fuel, Task::AfterView(saved@), st),
    } }
}

#[logic]
#[variant(frames.len())]
pub fn safe_frames(fuel: Int, frames: Seq<Frame>, st: (Seq<Value>, Int)) -> bool {
    pearlite! {
        if frames.len() == 0 { true }
        else { safe_frame(fuel, frames[frames.len() - 1], st)
              && safe_frames(fuel, frames.subsequence(0, frames.len() - 1),
                             denote_frame(fuel, frames[frames.len() - 1], st)) }
    }
}

#[logic]
#[ensures(denote_frames(fuel, frames.push_back(f), st)
          == denote_frames(fuel, frames, denote_frame(fuel, f, st)))]
pub fn lemma_frames_push(fuel: Int, frames: Seq<Frame>, f: Frame, st: (Seq<Value>, Int)) {
    pearlite! {
        let pushed = frames.push_back(f);
        proof_assert!(pushed.len() == frames.len() + 1);
        proof_assert!(pushed[pushed.len() - 1] == f);
        proof_assert!(pushed.subsequence(0, pushed.len() - 1).ext_eq(frames));
    }
}

#[logic]
#[ensures(safe_frames(fuel, frames.push_back(f), st)
          == (safe_frame(fuel, f, st) && safe_frames(fuel, frames, denote_frame(fuel, f, st))))]
pub fn lemma_safe_frames_push(fuel: Int, frames: Seq<Frame>, f: Frame, st: (Seq<Value>, Int)) {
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
#[ensures(denote(fuel, Task::Run(Code::Op(Instr::View(Box::new(body), newctx), Box::new(rest))), st)
          == denote(fuel - 1, Task::Run(rest),
                 denote(fuel - 1, Task::AfterView(st.1),
                     denote(fuel - 1, Task::Run(body), (st.0, newctx@)))))]
pub fn lemma_view(fuel: Int, body: Code, newctx: i64, rest: Code, st: (Seq<Value>, Int)) {}
#[logic]
#[requires(fuel >= 1)]
#[ensures(denote(fuel, Task::AfterView(saved), st) == (st.0, saved))]
pub fn lemma_afterview(fuel: Int, saved: Int, st: (Seq<Value>, Int)) {}

/// State: value stack + a context bundle.
pub struct State { stack: Vec<Value>, ctx: i64 }
impl View for State {
    type ViewTy = (Seq<Value>, Int);
    #[logic]
    fn view(self) -> (Seq<Value>, Int) { pearlite! { (self.stack@, self.ctx@) } }
}
impl State {
    #[ensures((^self)@ == ((self@).0.push_back(v), (self@).1))]
    fn push_val(&mut self, v: Value) { self.stack.push(v); }
    #[ensures(result@ == (self@).1)]
    fn get_ctx(&self) -> i64 { self.ctx }
    #[ensures((^self)@ == ((self@).0, c@))]
    fn set_ctx(&mut self, c: i64) { self.ctx = c; }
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
        Instr::Push(Value::Int(n)) => Instr::Push(Value::Int(*n)),
        Instr::Push(Value::Bool(b)) => Instr::Push(Value::Bool(*b)),
        Instr::View(b, c) => Instr::View(Box::new(clone_code(b)), *c),
    }
}

/// **One work-list step**.
#[requires(frames@.len() >= 1)]
#[requires(safe_frames(*fuel, frames@, state@))]
#[requires(*fuel >= 1)]
#[ensures(result ==> denote_frames(*fuel, (^frames)@, (^state)@) == denote_frames(*fuel, frames@, state@))]
#[ensures(result ==> safe_frames(*fuel, (^frames)@, (^state)@))]
fn run_step(fuel: Snapshot<Int>, frames: &mut Vec<Frame>, state: &mut State) -> bool {
    let inv = snapshot!(denote_frames(*fuel, frames@, state@));
    let below = snapshot!(frames@.subsequence(0, frames@.len() - 1));
    let top = snapshot!(frames@[frames@.len() - 1]);
    proof_assert!(frames@.ext_eq((*below).push_back(*top)));
    let fr = frames.pop().unwrap();
    proof_assert!(fr == *top);
    proof_assert!(frames@.ext_eq(*below));
    proof_assert!(safe_frame(*fuel, *top, state@));
    proof_assert!(safe_frames(*fuel, *below, denote_frame(*fuel, *top, state@)));
    match fr {
        Frame::AfterViewFrame(saved) => {
            let s0 = snapshot!(state@);
            let savedc = snapshot!(saved@);
            state.set_ctx(saved);
            let s2 = snapshot!(state@);
            proof_assert!((*s2) == ((*s0).0, *savedc));
            proof_assert!(
                lemma_afterview(*fuel, *savedc, *s0);
                lemma_frames_push(*fuel, *below, *top, *s0);
                lemma_safe_frames_push(*fuel, *below, *top, *s0);
                denote_frame(*fuel, *top, *s0) == *s2;
                true);
            proof_assert!(denote_frames(*fuel, frames@, state@) == *inv);
            proof_assert!(safe_frames(*fuel, frames@, state@));
            true
        }
        Frame::Run(code) => match *code {
            Code::Halt => {
                proof_assert!(lemma_frames_push(*fuel, *below, *top, state@); true);
                proof_assert!(lemma_safe_frames_push(*fuel, *below, *top, state@); true);
                proof_assert!(denote_frames(*fuel, frames@, state@) == *inv);
                proof_assert!(safe_frames(*fuel, frames@, state@));
                true
            }
            Code::Op(instr, rest) => {
                let restc = snapshot!(*rest);
                let s0 = snapshot!(state@);
                match instr {
                    Instr::Push(v) => {
                        let vc = snapshot!(v);
                        state.push_val(v);
                        frames.push(Frame::Run(rest));
                        let s1 = snapshot!(state@);
                        proof_assert!((*s1) == ((*s0).0.push_back(*vc), (*s0).1));
                        proof_assert!(lemma_mono(*fuel - 1, *fuel, Task::Run(*restc), *s1); true);
                        proof_assert!(lemma_safe_mono(*fuel - 1, *fuel, Task::Run(*restc), *s1); true);
                        proof_assert!(lemma_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)), *s1); true);
                        proof_assert!(lemma_safe_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)), *s1); true);
                        proof_assert!(lemma_frames_push(*fuel, *below, *top, *s0); true);
                        proof_assert!(lemma_safe_frames_push(*fuel, *below, *top, *s0); true);
                        proof_assert!(denote_frames(*fuel, frames@, state@) == *inv);
                        proof_assert!(safe_frames(*fuel, frames@, state@));
                        true
                    }
                    Instr::View(body, newctx) => {
                        let bodyc = snapshot!(*body);
                        let nc = newctx;
                        let saved = state.get_ctx();   // saved@ == (*s0).1
                        proof_assert!(saved@ == (*s0).1);
                        state.set_ctx(newctx);
                        let s1 = snapshot!(state@);
                        proof_assert!((*s1) == ((*s0).0, nc@));
                        frames.push(Frame::Run(rest));
                        frames.push(Frame::AfterViewFrame(saved));
                        let x1 = snapshot!(frames@);
                        frames.push(Frame::Run(Box::new(clone_code(&body))));
                        proof_assert!(
                            lemma_view(*fuel, *bodyc, nc, *restc, *s0);
                            lemma_mono(*fuel - 1, *fuel, Task::Run(*bodyc), *s1);
                            lemma_safe_mono(*fuel - 1, *fuel, Task::Run(*bodyc), *s1);
                            lemma_mono(*fuel - 1, *fuel, Task::AfterView(saved@), denote(*fuel - 1, Task::Run(*bodyc), *s1));
                            lemma_safe_mono(*fuel - 1, *fuel, Task::AfterView(saved@), denote(*fuel - 1, Task::Run(*bodyc), *s1));
                            lemma_mono(*fuel - 1, *fuel, Task::Run(*restc),
                                       denote(*fuel - 1, Task::AfterView(saved@), denote(*fuel - 1, Task::Run(*bodyc), *s1)));
                            lemma_safe_mono(*fuel - 1, *fuel, Task::Run(*restc),
                                       denote(*fuel - 1, Task::AfterView(saved@), denote(*fuel - 1, Task::Run(*bodyc), *s1)));
                            true);
                        proof_assert!(
                            lemma_frames_push(*fuel, *x1, Frame::Run(Box::new(*bodyc)), *s1);
                            lemma_safe_frames_push(*fuel, *x1, Frame::Run(Box::new(*bodyc)), *s1);
                            lemma_frames_push(*fuel, (*below).push_back(Frame::Run(Box::new(*restc))),
                                Frame::AfterViewFrame(saved), denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1));
                            lemma_safe_frames_push(*fuel, (*below).push_back(Frame::Run(Box::new(*restc))),
                                Frame::AfterViewFrame(saved), denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1));
                            lemma_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)),
                                denote_frame(*fuel, Frame::AfterViewFrame(saved),
                                    denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1)));
                            lemma_safe_frames_push(*fuel, *below, Frame::Run(Box::new(*restc)),
                                denote_frame(*fuel, Frame::AfterViewFrame(saved),
                                    denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1)));
                            lemma_frames_push(*fuel, *below, *top, *s0);
                            lemma_safe_frames_push(*fuel, *below, *top, *s0);
                            true);
                        // Bridge: the frame fold carries `AfterViewFrame(saved)` whose
                        // `denote` uses `saved@`, while `lemma_view` produces the same step
                        // with `(*s0).1`. We proved `saved@ == (*s0).1`, but the congruence
                        // does not fire under the nested `denote(AfterView(.), .)` on its own;
                        // assert the specific equality so the two folds line up.
                        proof_assert!(
                            denote_frame(*fuel, Frame::AfterViewFrame(saved),
                                denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1))
                            == denote(*fuel, Task::AfterView((*s0).1),
                                denote_frame(*fuel, Frame::Run(Box::new(*bodyc)), *s1)));
                        proof_assert!(denote_frames(*fuel, frames@, state@) == *inv);
                        proof_assert!(safe_frames(*fuel, frames@, state@));
                        true
                    }
                }
            }
        }
    }
}

/// **THE WORK-LIST THEOREM (VIEW with context save/restore).**
#[variant(n)]
#[requires(safe_frames(*fuel, frames@, state@))]
#[requires(*fuel >= 1)]
#[ensures(result ==> (^state)@ == denote_frames(*fuel, frames@, state@) && (^frames)@.len() == 0)]
pub fn run(n: usize, fuel: Snapshot<Int>, frames: &mut Vec<Frame>, state: &mut State) -> bool {
    if frames.len() == 0 {
        proof_assert!(denote_frames(*fuel, frames@, state@) == state@);
        return true;
    }
    if n == 0 { return false; }
    let inv = snapshot!(denote_frames(*fuel, frames@, state@));
    if !run_step(fuel, frames, state) { return false; }
    proof_assert!(denote_frames(*fuel, frames@, state@) == *inv);
    run(n - 1, fuel, frames, state)
}
