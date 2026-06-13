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

**Verdict:** `Proved (3 files) ✔` (Creusot → Why3 → Z3/CVC5/Alt-Ergo/CVC4).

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

## Status — model-level core; what remains

This proves the **shape** of MIR-FAILWITH-TRIGGERS on a reference model — exactly
the role `mir-creusot-effectconfine-spike`'s capability core plays for
MIR-EFFECT-CONFINE / A18. It reduces A13's interpreter half from a *wholesale
posit* to:

1. **Executable wiring (`MIR-UNIFY`)** — restate the theorem over the real
   `Instruction::Failwith` / `InterpretError::FailedWith` (not this recopy enum),
   on the shipping `interpret`. Gated on the same consolidation as A18.b.
2. **Failure propagation through a program** (a `run`/`denote` that short-circuits
   on the first `Failwith` ⇒ `Err`) — the "trigger reaches the revert pair"
   composition; a natural next increment on top of this per-opcode core.

Bilateral interface: NAC assumption **A13** (the consumer,
`nac-creusot-iface-spike`) ↔ this property (the owner). See the NAC dashboard's
A13 card and the MIR dashboard's MIR-FAILWITH-TRIGGERS (`mir-creusot-spec.md`,
plan step #6).
