//! Creusot spike — **`FAILWITH` produces the failure signal** (the NAC seam,
//! A13's interpreter half / `MIR-FAILWITH-TRIGGERS`).
//!
//! The cross-runtime (NAC) campaign proves a Michelson group reverts atomically
//! *once a failure signal arrives* — but it has no interpreter in its model, so
//! it cannot state that `FAILWITH` actually **produces** that signal (assumption
//! A13). An audit (2026-06-13) found this is **not** covered by the existing
//! `interp ≡ denote` work: those theorems are *success-gated* — their failure
//! arm is `Err(_) => true` (claims nothing) or, under a `safe` precondition,
//! `Err(_) => false` (failure can't happen). `Failwith` is absent from every
//! proved `step`/`denote`.
//!
//! This spike closes the **model-level core**: a dispatch `exec_one` whose
//! post-condition **positively constrains the failure branch** — executing
//! `Failwith` lands on `Err(FailedWith(top))` (never `Ok`), and no total opcode
//! fails. Mirrors the real interpreter's
//! `I::Failwith(ty) => return Err(InterpretError::FailedWith(ty, x))`
//! (`mir/src/interpreter.rs:2367`). Reducing it to the shipping interpreter is
//! the executable wiring (`MIR-UNIFY`), exactly like MIR-EFFECT-CONFINE.
//!
//! Stack shape mirrors ../mir-creusot-step-spike: `Vec<Rc<Value>>`, `Value`
//! `Int`-only (orthogonal variants are an extension). Total opcodes are kept
//! non-arithmetic (Push/Dup/Drop/Swap) so the failure theorem is isolated from
//! overflow side-conditions.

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
    Dup,
    Drop,
    Swap,
    Failwith,
}

/// The failure value produced by `FAILWITH` — carries the popped top, exactly
/// as the real `InterpretError::FailedWith(ty, v)` carries the failing value.
pub enum Failure {
    FailedWith(i64),
}

#[logic]
pub fn is_failwith(i: Instr) -> bool {
    pearlite! { match i { Instr::Failwith => true, _ => false } }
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

/// Success-semantics of the **total** opcodes (Failwith has none — it is the
/// one opcode that fails; `step` returns the unchanged stack for it, never used
/// because the `Ok` arm of `exec_one` excludes Failwith).
#[logic]
pub fn step(i: Instr, s: Seq<Int>) -> Seq<Int> {
    pearlite! {
        match i {
            Instr::Push(n) => s.push_back(n@),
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
            Instr::Failwith => s,
        }
    }
}

/// Well-formedness: enough operands. `Failwith` needs a value to fail with.
#[logic]
pub fn wf(i: Instr, s: Seq<Int>) -> bool {
    pearlite! {
        match i {
            Instr::Push(_)  => true,
            Instr::Dup      => s.len() >= 1,
            Instr::Drop     => s.len() >= 1,
            Instr::Swap     => s.len() >= 2,
            Instr::Failwith => s.len() >= 1,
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

    /// **The theorem.** One dispatch over all opcodes, returning success or
    /// failure. The post-condition **positively constrains both branches**:
    ///
    /// * `Ok(())`  ⟹ the opcode is **not** `Failwith` and the model stack
    ///   advanced by `step` — the success-correctness half;
    /// * `Err(f)`  ⟹ the opcode **is** `Failwith` and `f` carries exactly the
    ///   top operand: `FailedWith(top)`.
    ///
    /// Contrast the existing `interp ≡ denote` spikes whose failure arm is
    /// `Err(_) => true`. Here the failure branch is the load-bearing claim:
    /// `FAILWITH` ⇒ failure, never a normal return.
    #[requires(wf(*instr, model(self@)))]
    #[ensures(match result {
        Ok(_)  => !is_failwith(*instr) && model((^self)@) == step(*instr, model(self@)),
        Err(f) => is_failwith(*instr)
                  && (match f { Failure::FailedWith(n) =>
                        n@ == model(self@)[model(self@).len() - 1] }),
    })]
    pub fn exec_one(&mut self, instr: &Instr) -> Result<(), Failure> {
        let old = snapshot!(self@);
        match instr {
            Instr::Push(n) => {
                self.push(Rc::new(Value::Int(*n)));
                proof_assert!(model(self@).ext_eq(step(*instr, model(*old))));
                Ok(())
            }
            Instr::Dup => {
                let a = self.pop();
                let a2 = a.clone();
                self.push(a);
                self.push(a2);
                proof_assert!(model(self@).ext_eq(step(*instr, model(*old))));
                Ok(())
            }
            Instr::Drop => {
                let _ = self.pop();
                proof_assert!(model(self@).ext_eq(step(*instr, model(*old))));
                Ok(())
            }
            Instr::Swap => {
                let a = self.pop();
                let b = self.pop();
                self.push(a);
                self.push(b);
                proof_assert!(model(self@).ext_eq(step(*instr, model(*old))));
                Ok(())
            }
            Instr::Failwith => {
                let v = self.pop();
                let Value::Int(x) = &*v;
                proof_assert!((*x)@ == model(*old)[model(*old).len() - 1]);
                Err(Failure::FailedWith(*x))
            }
        }
    }
}

// ---------------------------------------------------------------------------
// FAILURE PROPAGATION THROUGH A PROGRAM (the "trigger reaches the outcome").
//
// The denotation of a *whole program* with failure. `Seq<Int>`/`Int` can't be
// runtime enum fields, so the outcome is modelled by three logic functions over
// the SAME short-circuiting recursion:
//   * `fails`       — does the program reach a `FAILWITH` on the Normal path?
//   * `failval`     — the value it fails with (meaningful iff `fails`);
//   * `final_stack` — the resulting stack (meaningful iff `!fails`).
// `run` executes `exec_one` in a loop, returning early on the first `Err`. The
// theorem: `run ≡ denote` on BOTH branches — `Ok ⟺ !fails` (stack = final_stack)
// and `Err ⟺ fails` (carried value = failval). So a program containing a
// reachable `FAILWITH` necessarily returns `Err` — the failure propagates.
// ---------------------------------------------------------------------------

/// Does the program reach a `FAILWITH` (short-circuiting on the first one)?
#[logic]
#[variant(prog.len())]
pub fn fails(prog: Seq<Instr>, s: Seq<Int>) -> bool {
    pearlite! {
        if prog.len() == 0 { false }
        else if is_failwith(prog[0]) { true }
        else { fails(prog.subsequence(1, prog.len()), step(prog[0], s)) }
    }
}

/// The value the program fails with (meaningful only when `fails` holds).
#[logic]
#[variant(prog.len())]
pub fn failval(prog: Seq<Instr>, s: Seq<Int>) -> Int {
    pearlite! {
        if prog.len() == 0 { 0 }
        else if is_failwith(prog[0]) { s[s.len() - 1] }
        else { failval(prog.subsequence(1, prog.len()), step(prog[0], s)) }
    }
}

/// The resulting stack when the program does **not** fail (the success fold).
#[logic]
#[variant(prog.len())]
pub fn final_stack(prog: Seq<Instr>, s: Seq<Int>) -> Seq<Int> {
    pearlite! {
        if prog.len() == 0 { s }
        else if is_failwith(prog[0]) { s }
        else { final_stack(prog.subsequence(1, prog.len()), step(prog[0], s)) }
    }
}

/// Well-formedness along the **executed** prefix (up to and including the first
/// `FAILWITH`); nothing runs after a failure, so no `wf` is required past it.
#[logic]
#[variant(prog.len())]
pub fn safe(prog: Seq<Instr>, s: Seq<Int>) -> bool {
    pearlite! {
        if prog.len() == 0 { true }
        else {
            wf(prog[0], s)
            && (if is_failwith(prog[0]) { true }
                else { safe(prog.subsequence(1, prog.len()), step(prog[0], s)) })
        }
    }
}

/// **Failure propagation.** Run the program; the outcome matches the denotation
/// on both branches — a reachable `FAILWITH` propagates to `Err(FailedWith(v))`,
/// a failure-free program to `Ok` with the success stack.
#[requires(safe(prog@, Seq::empty()))]
#[ensures(match result {
    Ok(stack) => !fails(prog@, Seq::empty())
                 && model(stack@) == final_stack(prog@, Seq::empty()),
    Err(f)    => fails(prog@, Seq::empty())
                 && (match f { Failure::FailedWith(n) =>
                        n@ == failval(prog@, Seq::empty()) }),
})]
pub fn run(prog: &[Instr]) -> Result<Stack, Failure> {
    let mut stack = Stack(Vec::new());
    proof_assert!(model(stack@).ext_eq(Seq::empty()));
    let mut i = 0;
    #[invariant(i@ <= prog@.len())]
    #[invariant(safe(prog@.subsequence(i@, prog@.len()), model(stack@)))]
    #[invariant(fails(prog@, Seq::empty())
                == fails(prog@.subsequence(i@, prog@.len()), model(stack@)))]
    #[invariant(failval(prog@, Seq::empty())
                == failval(prog@.subsequence(i@, prog@.len()), model(stack@)))]
    #[invariant(final_stack(prog@, Seq::empty())
                == final_stack(prog@.subsequence(i@, prog@.len()), model(stack@)))]
    while i < prog.len() {
        let old = snapshot!(stack@);
        proof_assert!(prog@.subsequence(i@, prog@.len())[0] == prog@[i@]);
        proof_assert!(
            prog@.subsequence(i@, prog@.len()).subsequence(1, prog@.len() - i@)
                == prog@.subsequence(i@ + 1, prog@.len()));
        match stack.exec_one(&prog[i]) {
            Ok(()) => {
                // prog[i] is total: the three denotations unfold past it.
                proof_assert!(!is_failwith(prog@[i@]));
                i += 1;
            }
            Err(f) => {
                // prog[i] IS failwith: the program fails here, with the top.
                proof_assert!(is_failwith(prog@[i@]));
                proof_assert!(fails(prog@.subsequence(i@, prog@.len()), model(*old)));
                proof_assert!(match f { Failure::FailedWith(n) =>
                    n@ == failval(prog@.subsequence(i@, prog@.len()), model(*old)) });
                return Err(f);
            }
        }
    }
    Ok(stack)
}
