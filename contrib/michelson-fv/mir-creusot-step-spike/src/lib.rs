//! Creusot spike — **per-instruction correctness of the interpreter**.
//!
//! This is the realistic shape for verifying the real MIR interpreter: instead
//! of one monolithic proof, give a per-instruction **reference semantics**
//! `step(instr, S)` and prove the interpreter's dispatch `exec_one` implements it
//! for *every* instruction — `model(after) == step(instr, model(before))`. Each
//! `match` arm is one instruction's refinement; the whole-program correctness
//! (`run ≡ fold step`) then follows by composition (see ../mir-creusot-opt-spike).
//!
//! Faithful stack shape: `Vec<Rc<Value>>` (a `Value` enum behind an immutable
//! `Rc`). `Value` is `Int`-only here for a clean reference; more variants are an
//! orthogonal extension (the `Rc` axis is shown free in ../mir-creusot-rc-spike).

use creusot_std::prelude::*;
use std::rc::Rc;

pub enum Value {
    Int(i64),
}

#[logic]
pub fn ival(v: Value) -> Int {
    pearlite! { match v { Value::Int(n) => n@ } }
}

pub enum Instr {
    Push(i64),
    Add,
    Dup,
    Drop,
    Swap,
}

pub struct Stack(Vec<Rc<Value>>);

impl View for Stack {
    type ViewTy = Seq<Rc<Value>>;
    #[logic]
    fn view(self) -> Seq<Rc<Value>> {
        pearlite! { self.0@ }
    }
}

/// Logic model: the stack of integers behind the `Rc<Value>`s.
#[logic]
pub fn model(s: Seq<Rc<Value>>) -> Seq<Int> {
    pearlite! { Seq::create(s.len(), |i: Int| ival(*s[i]@)) }
}

/// Per-instruction **reference semantics**, on the model stack.
#[logic]
pub fn step(i: Instr, s: Seq<Int>) -> Seq<Int> {
    pearlite! {
        match i {
            Instr::Push(n) => s.push_back(n@),
            Instr::Add =>
                if s.len() >= 2 {
                    s.subsequence(0, s.len() - 2)
                     .push_back(s[s.len() - 1] + s[s.len() - 2])
                } else { s },
            Instr::Dup =>
                if s.len() >= 1 { s.push_back(s[s.len() - 1]) } else { s },
            Instr::Drop =>
                if s.len() >= 1 { s.subsequence(0, s.len() - 1) } else { s },
            Instr::Swap =>
                if s.len() >= 2 {
                    s.subsequence(0, s.len() - 2)
                     .push_back(s[s.len() - 1])
                     .push_back(s[s.len() - 2])
                } else { s },
        }
    }
}

/// Per-instruction well-formedness (enough operands; ADD does not overflow).
#[logic]
pub fn wf(i: Instr, s: Seq<Int>) -> bool {
    pearlite! {
        match i {
            Instr::Push(_) => true,
            Instr::Add =>
                s.len() >= 2
                && i64::MIN@ <= s[s.len() - 1] + s[s.len() - 2]
                && s[s.len() - 1] + s[s.len() - 2] <= i64::MAX@,
            Instr::Dup  => s.len() >= 1,
            Instr::Drop => s.len() >= 1,
            Instr::Swap => s.len() >= 2,
        }
    }
}

impl Stack {
    #[ensures((^self)@ == self@.push_back(v))]
    fn push(&mut self, v: Rc<Value>) {
        self.0.push(v);
    }

    #[requires(self@.len() > 0)]
    #[ensures(result == self@[self@.len() - 1])]
    #[ensures(self@ == (^self)@.push_back(result))]
    fn pop(&mut self) -> Rc<Value> {
        self.0.pop().unwrap()
    }

    /// **Instruction-by-instruction correctness**: the interpreter's dispatch
    /// implements the reference `step` for every instruction.
    #[requires(wf(*instr, model(self@)))]
    #[ensures(model((^self)@) == step(*instr, model(self@)))]
    pub fn exec_one(&mut self, instr: &Instr) {
        let old = snapshot!(self@);
        match instr {
            Instr::Push(n) => {
                self.push(Rc::new(Value::Int(*n)));
                proof_assert!(model(self@).ext_eq(step(*instr, model(*old))));
            }
            Instr::Add => {
                let a = self.pop();
                let b = self.pop();
                let Value::Int(x) = &*a;
                let Value::Int(y) = &*b;
                self.push(Rc::new(Value::Int(*x + *y)));
                proof_assert!((*x + *y)@
                    == model(*old)[model(*old).len() - 1] + model(*old)[model(*old).len() - 2]);
                proof_assert!(model((*old).subsequence(0, (*old).len() - 2))
                    .ext_eq(model(*old).subsequence(0, model(*old).len() - 2)));
                proof_assert!(model(self@).ext_eq(step(*instr, model(*old))));
            }
            Instr::Dup => {
                let a = self.pop();
                let a2 = a.clone();
                self.push(a);
                self.push(a2);
                proof_assert!(model(self@).ext_eq(step(*instr, model(*old))));
            }
            Instr::Drop => {
                let _ = self.pop();
                proof_assert!(model(self@).ext_eq(step(*instr, model(*old))));
            }
            Instr::Swap => {
                let a = self.pop();
                let b = self.pop();
                self.push(a);
                self.push(b);
                proof_assert!(model(self@).ext_eq(step(*instr, model(*old))));
            }
        }
    }
}

// ---------------------------------------------------------------------------
// Whole-interpreter correctness, built FROM the per-instruction lemma.
// `denote` is the fold of `step`; `run` applies `exec_one` in a loop. Because
// each step matches `step` (exec_one), the loop matches `denote` — composition.
// ---------------------------------------------------------------------------

#[logic]
#[variant(prog.len())]
pub fn denote(prog: Seq<Instr>, s: Seq<Int>) -> Seq<Int> {
    pearlite! {
        if prog.len() == 0 { s }
        else { denote(prog.subsequence(1, prog.len()), step(prog[0], s)) }
    }
}

#[logic]
#[variant(prog.len())]
pub fn safe(prog: Seq<Instr>, s: Seq<Int>) -> bool {
    pearlite! {
        if prog.len() == 0 { true }
        else { wf(prog[0], s) && safe(prog.subsequence(1, prog.len()), step(prog[0], s)) }
    }
}

#[requires(safe(prog@, Seq::empty()))]
#[ensures(model(result@) == denote(prog@, Seq::empty()))]
pub fn run(prog: &[Instr]) -> Stack {
    let mut stack = Stack(Vec::new());
    proof_assert!(model(stack@).ext_eq(Seq::empty()));
    let mut i = 0;
    #[invariant(i@ <= prog@.len())]
    #[invariant(safe(prog@.subsequence(i@, prog@.len()), model(stack@)))]
    #[invariant(denote(prog@, Seq::empty())
                == denote(prog@.subsequence(i@, prog@.len()), model(stack@)))]
    while i < prog.len() {
        proof_assert!(prog@.subsequence(i@, prog@.len())[0] == prog@[i@]);
        proof_assert!(
            prog@.subsequence(i@, prog@.len()).subsequence(1, prog@.len() - i@)
                == prog@.subsequence(i@ + 1, prog@.len()));
        stack.exec_one(&prog[i]);
        i += 1;
    }
    stack
}
