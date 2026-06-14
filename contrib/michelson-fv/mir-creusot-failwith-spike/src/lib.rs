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
//! This spike proves, at model level: (1) a dispatch `exec_one` whose
//! post-condition **positively constrains the failure branch** — executing
//! `Failwith(ty)` lands on `Err(FailedWith(ty, top))` (never `Ok`), and no total
//! opcode fails; (2) whole-program **propagation** — a reachable `FAILWITH`
//! makes `run` return `Err(FailedWith(ty, v))`.
//!
//! **Fidelity to the real types (MIR-UNIFY down-payment, 2026-06-14).** The
//! failure now carries `(Ty, value)`, faithful to the real
//! `InterpretError::FailedWith(Type, TypedValue<'a>)` (`mir/src/interpreter.rs:52`)
//! and `Instruction::Failwith(Type)` (`mir/src/ast.rs:1677`) — the real arm is
//! `I::Failwith(ty) => { let x = pop!(); return Err(InterpretError::FailedWith(ty.clone(), x)) }`
//! (`interpreter.rs:2365`). `Ty` is a fieldless stand-in for the real recursive
//! `Type`: the theorem carries the type **unchanged**, so its structure is
//! irrelevant — only that the produced failure preserves the instruction's type
//! and the popped value. This closes the "bespoke `Error::Failed`" fidelity gap
//! the audit flagged; the remaining gap is the executable dispatch over the real
//! crate (`MIR-UNIFY`).

use creusot_std::prelude::*;
use std::rc::Rc;

pub enum Value {
    Int(i64),
}

#[logic]
pub fn ival(v: Value) -> Int {
    pearlite! { match v { Value::Int(n) => n@ } }
}

/// Fieldless stand-in for the real recursive `Type` (`mir/src/ast.rs`). The
/// FAILWITH theorem carries the type unchanged, so only its identity matters.
/// No `#[derive]` (the Creusot prelude shadows the std derives); structural
/// equality is the logic function `ty_eq`.
pub enum Ty {
    Unit,
    Int,
}

/// Structural equality on `Ty` at the logic level (avoids requiring `DeepModel`
/// for `==` in specs).
#[logic]
pub fn ty_eq(a: Ty, b: Ty) -> bool {
    pearlite! {
        match a {
            Ty::Unit => match b { Ty::Unit => true,  Ty::Int => false },
            Ty::Int  => match b { Ty::Unit => false, Ty::Int => true  },
        }
    }
}

pub enum Instr {
    Push(i64),
    Dup,
    Drop,
    Swap,
    /// `Instruction::Failwith(Type)` — carries the static type, as on master.
    Failwith(Ty),
}

/// Faithful to `InterpretError::FailedWith(Type, TypedValue)` — the static type
/// and the popped value.
pub enum Failure {
    FailedWith(Ty, i64),
}

#[logic]
pub fn is_failwith(i: Instr) -> bool {
    pearlite! { match i { Instr::Failwith(_) => true, _ => false } }
}

/// The type carried by a `Failwith` (default `Unit` for non-failwith — unused).
#[logic]
pub fn failwith_ty(i: Instr) -> Ty {
    pearlite! { match i { Instr::Failwith(t) => t, _ => Ty::Unit } }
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
            Instr::Failwith(_) => s,
        }
    }
}

/// Well-formedness: enough operands. `Failwith` needs a value to fail with.
#[logic]
pub fn wf(i: Instr, s: Seq<Int>) -> bool {
    pearlite! {
        match i {
            Instr::Push(_)     => true,
            Instr::Dup         => s.len() >= 1,
            Instr::Drop        => s.len() >= 1,
            Instr::Swap        => s.len() >= 2,
            Instr::Failwith(_) => s.len() >= 1,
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
    ///   advanced by `step`;
    /// * `Err(f)`  ⟹ the opcode **is** `Failwith(ty)` and `f` is
    ///   `FailedWith(ty, top)` — the instruction's type, and the popped top.
    ///
    /// Contrast the existing `interp ≡ denote` spikes whose failure arm is
    /// `Err(_) => true`. Here the failure branch is the load-bearing claim.
    #[requires(wf(*instr, model(self@)))]
    #[ensures(match result {
        Ok(_)  => !is_failwith(*instr) && model((^self)@) == step(*instr, model(self@)),
        Err(f) => is_failwith(*instr)
                  && (match f { Failure::FailedWith(t, n) =>
                        ty_eq(t, failwith_ty(*instr))
                        && n@ == model(self@)[model(self@).len() - 1] }),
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
            Instr::Failwith(ty) => {
                let v = self.pop();
                let Value::Int(x) = &*v;
                proof_assert!((*x)@ == model(*old)[model(*old).len() - 1]);
                // rebuild the type by match (Ty derives nothing — no Clone/Copy)
                let t = match ty { Ty::Unit => Ty::Unit, Ty::Int => Ty::Int };
                proof_assert!(ty_eq(t, failwith_ty(*instr)));
                Err(Failure::FailedWith(t, *x))
            }
        }
    }
}

// ---------------------------------------------------------------------------
// FAILURE PROPAGATION THROUGH A PROGRAM (the "trigger reaches the outcome").
//
// `Seq<Int>`/`Int`/`Ty` aren't runtime enum fields, so the outcome is modelled
// by four logic functions over the SAME short-circuiting recursion:
//   * `fails`       — does the program reach a `FAILWITH` on the Normal path?
//   * `failty`      — the type it fails with (meaningful iff `fails`);
//   * `failval`     — the value it fails with (meaningful iff `fails`);
//   * `final_stack` — the resulting stack (meaningful iff `!fails`).
// `run` executes `exec_one` in a loop, returning on the first `Err`. The
// theorem: `run ≡ denote` on BOTH branches — a reachable `FAILWITH` propagates
// to `Err(FailedWith(failty, failval))`.
// ---------------------------------------------------------------------------

#[logic]
#[variant(prog.len())]
pub fn fails(prog: Seq<Instr>, s: Seq<Int>) -> bool {
    pearlite! {
        if prog.len() == 0 { false }
        else if is_failwith(prog[0]) { true }
        else { fails(prog.subsequence(1, prog.len()), step(prog[0], s)) }
    }
}

#[logic]
#[variant(prog.len())]
pub fn failty(prog: Seq<Instr>, s: Seq<Int>) -> Ty {
    pearlite! {
        if prog.len() == 0 { Ty::Unit }
        else if is_failwith(prog[0]) { failwith_ty(prog[0]) }
        else { failty(prog.subsequence(1, prog.len()), step(prog[0], s)) }
    }
}

#[logic]
#[variant(prog.len())]
pub fn failval(prog: Seq<Instr>, s: Seq<Int>) -> Int {
    pearlite! {
        if prog.len() == 0 { 0 }
        else if is_failwith(prog[0]) { s[s.len() - 1] }
        else { failval(prog.subsequence(1, prog.len()), step(prog[0], s)) }
    }
}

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
/// on both branches — a reachable `FAILWITH` propagates to
/// `Err(FailedWith(failty, failval))`, a failure-free program to `Ok` with the
/// success stack.
#[requires(safe(prog@, Seq::empty()))]
#[ensures(match result {
    Ok(stack) => !fails(prog@, Seq::empty())
                 && model(stack@) == final_stack(prog@, Seq::empty()),
    Err(f)    => fails(prog@, Seq::empty())
                 && (match f { Failure::FailedWith(t, n) =>
                        ty_eq(t, failty(prog@, Seq::empty()))
                        && n@ == failval(prog@, Seq::empty()) }),
})]
pub fn run(prog: &[Instr]) -> Result<Stack, Failure> {
    let mut stack = Stack(Vec::new());
    proof_assert!(model(stack@).ext_eq(Seq::empty()));
    let mut i = 0;
    #[invariant(i@ <= prog@.len())]
    #[invariant(safe(prog@.subsequence(i@, prog@.len()), model(stack@)))]
    #[invariant(fails(prog@, Seq::empty())
                == fails(prog@.subsequence(i@, prog@.len()), model(stack@)))]
    #[invariant(ty_eq(failty(prog@, Seq::empty()),
                failty(prog@.subsequence(i@, prog@.len()), model(stack@))))]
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
                proof_assert!(!is_failwith(prog@[i@]));
                i += 1;
            }
            Err(f) => {
                proof_assert!(is_failwith(prog@[i@]));
                proof_assert!(fails(prog@.subsequence(i@, prog@.len()), model(*old)));
                // failty/failval of a failwith-headed program unfold to the head's
                // type / the popped top:
                proof_assert!(ty_eq(
                    failty(prog@.subsequence(i@, prog@.len()), model(*old)),
                    failwith_ty(prog@[i@])));
                proof_assert!(failval(prog@.subsequence(i@, prog@.len()), model(*old))
                    == model(*old)[model(*old).len() - 1]);
                proof_assert!(match f { Failure::FailedWith(t, n) =>
                    ty_eq(t, failty(prog@, Seq::empty()))
                    && n@ == failval(prog@, Seq::empty()) });
                return Err(f);
            }
        }
    }
    Ok(stack)
}
