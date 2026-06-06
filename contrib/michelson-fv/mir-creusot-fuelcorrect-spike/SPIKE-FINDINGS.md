# Creusot spike — functional correctness of a fuel-recursive interpreter

**Date:** 2026-06-03
**The riskiest item** (labelled "research-grade"): not just *termination* of a
fuel-recursive interpreter, but proving it **computes the right result**
(`interp ≡ denote`) when the recursion is **non-structural** — `EXEC` re-enters
`interp` on a lambda body popped from the stack.

**Verdict:** `Proved (5 files) ✔`. `interp ≡ denote` holds for every `safe`
program, with `EXEC` re-entry. ~165 lines, **4 `proof_assert` hints**, no separate
lemma functions.

## What was proven
```rust
#[requires(safe(fuel@, *code, stack@))]
#[ensures(match result { Ok(()) => (^stack)@ == denote(fuel@, *code, stack@),
                         Err(_) => false })]
pub fn interp(fuel, code, stack) { … EXEC → interp(fuel-1, &body, stack) … }
```
`denote` and `safe` are fuel-bounded `#[logic]` functions (`#[variant(fuel)]`);
`interp` is the executable, recursive on the program tail AND on the EXEC'd lambda
body. The proof is **by the recursion**: each recursive `interp` call's
`#[ensures]` is the induction hypothesis, matched against the corresponding
`denote` unfolding.

## The cost (this is the de-risk number)
Auto-SMT got **37/40** goals with *zero* hints. Closing it took:
- a `snapshot!` of the entry stack;
- a one-step **unfold** of `denote`/`safe` before the tail recursion
  (`denote(fuel, code, old) == denote(fuel-1, rest, stack)` + the `safe` tail);
- for `EXEC`, an `ext_eq` that the popped stack is `old.subsequence(0, len-1)`.

That is **4 `proof_assert`s total** — ordinary deductive-verifier effort, not a
research project. Crucially, it required **no model bridge**: a `Vec<Value>` stack
has model `stack@ : Seq<Value>` directly.

## Why it matters
This was the last and hardest structural unknown for the *complete* interpreter.
`LOOP`/`ITER`/`DIP` have the same shape (re-enter on sub-code, fuel-bounded) and
the same proof pattern. With this retired, **every structural risk** (recursion,
non-structural termination, fuel, positivity, `Rc`, `&mut`, traits, crypto) is
proven tractable in Creusot — "complete interpreter" is now a matter of *coverage*
(grind the instruction set + value variants), not feasibility.

## Reproduce
```bash
cd contrib/mir-creusot-fuelcorrect-spike
eval $(opam env --switch=$HOME/.local/share/creusot --set-switch)
cargo creusot      # Proved (5 files) ✔
```
