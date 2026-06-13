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
