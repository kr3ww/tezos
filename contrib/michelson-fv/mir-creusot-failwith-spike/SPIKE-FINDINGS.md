# Creusot spike — `FAILWITH` produces the failure signal (MIR-FAILWITH-TRIGGERS)

**Date:** 2026-06-14
**Question:** can we machine-check that executing a Michelson `FAILWITH` actually
**produces** the failure signal — i.e. lands on the `Err`/abort outcome carrying
the failing value, and never returns a normal `(storage', ops)` — rather than
*assuming* it? This is the interpreter half of the cross-runtime (NAC) campaign's
assumption **A13** (the trigger half of NAC-ATOM-2), and the obligation
**MIR-FAILWITH-TRIGGERS**.

**Why it was open.** An audit (2026-06-13) of the existing `interp ≡ denote`
spikes found A13's interpreter half is **not** dischargeable by reuse: those
theorems are *success-gated* — their failure arm is `Err(_) => true` (claims
nothing; `g16`/`framemachine`) or, under a `safe` precondition, `Err(_) => false`
(failure can't happen; `unified`/`fuelcorrect`). `Failwith` is absent from every
proved `step`/`denote`/`Op` alphabet. The real interpreter does the right thing —
`I::Failwith(ty) => return Err(InterpretError::FailedWith(ty, x))`
(`mir/src/interpreter.rs:2367`) — but carries no Creusot contract.

**Verdict:** `Proved (8 files) ✔` (Creusot → Why3 → Z3/CVC5/Alt-Ergo/CVC4) —
the per-opcode core **and** whole-program failure propagation.

## What is proved

One dispatch `Stack::exec_one(&mut self, instr) -> Result<(), Failure>` over the
opcodes `{Push, Dup, Drop, Swap, Failwith}`, with a post-condition that
**positively constrains both branches**:

```rust
#[requires(wf(*instr, model(self@)))]
#[ensures(match result {
    Ok(_)  => !is_failwith(*instr) && model((^self)@) == step(*instr, model(self@)),
    Err(f) => is_failwith(*instr)
              && (match f { Failure::FailedWith(n) =>
                    n@ == model(self@)[model(self@).len() - 1] }),
})]
```

- **`Err(f)` ⟹ the opcode IS `Failwith`**, and `f` carries exactly the top
  operand (`FailedWith(top)`). This is the load-bearing claim the existing
  spikes dodge: `FAILWITH` ⇒ failure, never a normal return.
- **`Ok(())` ⟹ the opcode is NOT `Failwith`** and the model stack advanced by
  the reference `step` (the success-correctness half). So no total opcode fails,
  and `Failwith` is the unique failure source.

Faithful stack shape `Vec<Rc<Value>>` (mirrors `mir-creusot-step-spike`). Total
opcodes kept non-arithmetic so the failure theorem is isolated from overflow
side-conditions.

## Failure propagation through a program (2026-06-14)

The per-opcode core composes to a whole-program theorem. The program
denotation is given by three short-circuiting logic functions (no runtime
outcome enum, since `Seq<Int>`/`Int` aren't runtime fields): `fails` (does a
`FAILWITH` get reached on the Normal path?), `failval` (the value), and
`final_stack` (the success result). `run(prog) -> Result<Stack, Failure>`
executes `exec_one` in a loop, returning on the first `Err`. The theorem
**positively relates both outcomes**:

```rust
#[requires(safe(prog@, Seq::empty()))]
#[ensures(match result {
    Ok(stack) => !fails(prog@, Seq::empty())
                 && model(stack@) == final_stack(prog@, Seq::empty()),
    Err(f)    => fails(prog@, Seq::empty())
                 && (match f { Failure::FailedWith(n) => n@ == failval(prog@, Seq::empty()) }),
})]
```

So `run` returns `Err(FailedWith(v))` **exactly when** the program reaches a
`FAILWITH` (carrying the right value), and `Ok` with the success stack
otherwise. **A reachable `FAILWITH` necessarily propagates to failure** — the
"trigger reaches the outcome" composition.

## Status — model-level done; what remains

This proves the **shape** of MIR-FAILWITH-TRIGGERS on a reference model — both
the per-opcode trigger and the whole-program propagation — exactly the role
`mir-creusot-effectconfine-spike`'s capability core plays for
MIR-EFFECT-CONFINE / A18. The single remaining residual:

1. **Executable wiring (`MIR-UNIFY`)** — restate over the real
   `Instruction::Failwith` / `InterpretError::FailedWith` (not this recopy enum),
   on the shipping `interpret`. Gated on the same consolidation as A18.b.

Bilateral interface: NAC assumption **A13** (the consumer,
`nac-creusot-iface-spike`) ↔ this property (the owner). See the NAC dashboard's
A13 card and the MIR dashboard's MIR-FAILWITH-TRIGGERS (`mir-creusot-spec.md`,
plan step #6).
