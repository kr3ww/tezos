# Creusot spike — success-path CAPSTONE: general N-step `serve` loop (exact fold)

**Date:** 2026-06-14
**Goal:** lift the success-path content (`Applied` carries the exact transition)
from bounded programs to an **arbitrary N-step** program over **shared accounts**.

**Verdict:** `Proved (7 files) ✔` — no `#[trusted]`, no `admit`/`assume`.

## The wall, and how it was crossed

The naive fold over `Seq<u64>` fails: a step computes `s[from]@ − amt@` (an `Int`)
but you cannot store an `Int` into a `Seq<u64>` (`.set` needs `u64`, no `Int→u64`
in logic). **Fix: a `Seq<Int>` ghost model.** The executable carrier stays
`Vec<u64>`; the fold lives over `Seq<Int>` (`int_view = Seq::create(len, |i| s[i]@)`)
where computed values are unbounded `Int`. The only bridge is the lemma
`int_view_set`: `int_view(s.set(i,v)) == int_view(s).set(i, v@)`, proved by `ext_eq`.

## What is proved

For an arbitrary `ops: &[(usize,usize,u64)]` (accounts may repeat/share; only
per-step `from != to` + in-bounds):

- `Applied  ⟹ int_view((^w).state@) == fold(int_view(pre), ops)` — the **exact
  cumulative balances** of the whole program;
- `Reverted ⟹ (^w).state@ == pre@` — **atomic**, zero mutation.

`run_program` is two-phase: pre-flight fundability on a scratch copy (`fold_ok`
over the Int view of the pre-state), then — if fundable — replay on the working
copy. Promote-on-all-success / atomic-revert, no rollback.

## Proof structure (for reuse)

- `int_view` / `step` / `step_ok` / `fold` / `fold_ok` — logic fns over
  `Seq<Int>`; `fold`/`fold_ok` head-recursive with `#[variant(ops.len())]`.
- `int_view_set` — the `u64`↔`Int` bridge (invoked in `transfer` via
  `proof_assert! { int_view_set(*s0, from@, a-amt); true }`).
- `fold_snoc` — extending the consumed prefix by one op composes a single `step`
  onto the prefix-fold (induction over the head).
- `fold_ok_prefix` — prefix monotonicity of fundability (induction over the head).
- `transfer` — executable `Vec<u64>` step; postcondition stated as one `step`
  over `int_view` + a result-iff-`step_ok`.

## Verify

```
cd contrib/nac-fv/nac-creusot-success-loop-spike
eval $(opam env --switch=/home/saroupille/.local/share/creusot --set-switch)
export PATH=$PATH:$HOME/.cargo/bin:$HOME/.local/share/creusot/bin
timeout 1200 cargo creusot 2>&1 | tail -4
# → Proved (7 files) ✔
```

## Significance

This closes the success-path front at the **serve-loop** level: `Outcome::Applied`
now carries the exact cumulative state of an arbitrary CRAC program, the positive
complement to NAC's safety-under-failure — and it unblocks the `Seq<u64>` modeling
wall flagged earlier (the `Seq<Int>` ghost-model pattern is reusable for any
computed-value fold over a bounded-int container). The `Seq<Int>` pattern was
found by a dedicated investigation and re-proved verbatim in-repo.
