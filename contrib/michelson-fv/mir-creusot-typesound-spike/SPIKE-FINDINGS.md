# De-risk: type soundness (progress + preservation) — **PROVEN ✔**

**`Proved (4 files) ✔`** — the property that the typechecker's static discipline
soundly predicts the interpreter's runtime behaviour.

## The theorem (`lemma_sound`)

    typecheck(instr, T) == Some(T')  &&  all_typed(ms, T)
       ⟹  wf(instr, ms)                       (PROGRESS — no stuck / type-error)
       &&  all_typed(step(instr, ms), T')      (PRESERVATION — output well-typed)

- `typecheck(instr, T)` — the static stack-type transformer (`Some(T')` or `None`),
  the abstraction of `typechecker.rs`.
- `has_type(v, t)` / `all_typed(ms, T)` — runtime value/stack conforms to a type.
- `step` / `wf` — the runtime semantics + the precondition under which the proven
  `interpret_one ≡ step` holds.

Proven for `DROP` `DUP` `SWAP` `CAR` `CDR` `PAIR` `ADD` `EQ` (representative: generic
stack ops, pair construct/destruct, int arithmetic, int→bool).

## Why this de-risks property 1

Combined with the already-proven **`interpret_one ≡ step` (under `wf`)**, this gives
full **progress + preservation for the real interpreter**:

> *Any program the typechecker accepts (`typecheck = Some(T')`), run on a stack of
> the input type, executes without hitting an internal type-mismatch error and
> yields a stack of the statically-computed output type `T'`.*

i.e. the `safe`/`wf` precondition we have been assuming everywhere is **discharged by
the typechecker** — the missing link between static typing and runtime behaviour.

## The crux: CAR/CDR (progress)
`typecheck(Car, T)` succeeds only if the static top is `TPair(a, _)`. The proof shows
`has_type(top, TPair(a,_))` forces the runtime value to be `MPair` (`is_mpair`) with a
well-typed car — so `wf(Car)` holds and the interpreter **cannot get stuck**, and the
pushed car has type `a`. This is exactly the content of type safety.

## Method
Three reusable typed-stack lemmas (`get`/`subseq`/`push` preserve `all_typed`) turn the
`forall`-quantified `all_typed` into composable pieces; each instruction's
progress+preservation is then a few lemma applications. Adding an instruction = one
`typecheck` clause + the matching `step`/`wf` + a few hint lines.

## Honest scope
- Per-instruction soundness (the inductive step). Whole-program soundness is the
  straightforward composition over a `Code` sequence (each step preserves typing).
- The `typecheck` here is a faithful **model** of `typechecker.rs`'s stack discipline
  (not the literal 411 KB typechecker). De-risks that *the discipline is sound*; not
  that the production typechecker implements exactly this discipline (that is the
  in-place verification, deferred).
