# Creusot spike — fuel-recursive interpreter with control-flow re-entry (terminates)

**Date:** 2026-06-03
**Question:** the last structural unknown for the *complete* interpreter —
instructions whose handler **re-enters the interpreter on sub-code** (`EXEC`,
`LOOP`, `ITER`, `DIP`). These don't terminate structurally (a lambda body is
arbitrary code from the stack), so the interpreter needs **fuel**. Does Creusot
handle it, and can termination be proven?

**Verdict:** `Proved (3 files) ✔`. The fuel-recursive `interp` (with `EXEC`
re-entering on a lambda body popped from the stack) verifies **and is proven to
terminate** via `#[check(terminates)] #[variant(fuel@)]` — the fuel measure
strictly decreases on every recursive call.

## What it shows
- Creusot accepts a **recursive program interpreter** where the recursion is not
  structural (re-entry on stack-supplied code) — the Creusot analogue of Aeneas's
  `-use-fuel`, and in fact **stronger**: Aeneas's fuel just turns `interp` into a
  structural `Fixpoint`; here Creusot *proves* termination as an explicit
  guarantee.
- `EXEC` (run a lambda) is the representative case; `LOOP`/`ITER`/`DIP` have the
  same shape (re-enter on sub-code) and the same fuel treatment.

## Ergonomics notes (for the team)
- `#[check(terminates)]` is **strict and cascades**: every callee must also
  terminate. Two practical consequences here:
  - the `?` operator's `Try`/`FromResidual` desugaring is not terminates-checked,
    so errors are propagated by explicit `match` instead of `?`;
  - a **`Vec` stack** is used rather than a cons-list, because the derived `Clone`
    of a recursive cons-list is not auto-known to terminate (`Vec::push/pop` are).
- These are ergonomic, not fundamental. Full functional correctness of a looping
  instruction (vs a fuel-bounded denotation) is the same research-grade effort in
  any tool; this spike de-risks the **structure + termination**, which was the
  open question.

## Reproduce
```bash
cd contrib/mir-creusot-fuel-spike
eval $(opam env --switch=$HOME/.local/share/creusot --set-switch)
cargo creusot      # Proved (3 files) ✔  (includes the #[variant] termination proof)
```
