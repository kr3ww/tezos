# Creusot spike — success-path on the REAL serve recursion (exact fold)

**Date:** 2026-06-15 (audit follow-up)
**Verdict:** `Proved (3 files) ✔` — no `#[trusted]`.

## Why this spike

The capstone loop spike (`nac-creusot-success-loop-spike`) proved the N-step fold
with a **clone-and-replay** two-phase runner. The fidelity audit noted that is
*not* how the real `serve` works: `serve` (`nac-creusot-atom-spike`) **recurses
and applies in place** — `Transfer` applies `ledger_transfer` then recurses on the
continuation; a mid-program failure returns `Reverted` **without rolling back** the
earlier legs (rollback is the *outer CRAC frame's* job). So the clone-replay runner
proved a different algorithm.

## What is proved

A `serve` that mirrors the real recurse-and-apply structure — cons-list program
(`Transfer(from,to,amt,k) | Done`), fuel-bounded recursion (`#[variant(fuel@)]`),
`transfer`-then-recurse, mid-failure → `Reverted` (no rollback):

- **`Applied ⟹ int_view((^led).state@) == fold(int_view(pre), program)`** — the
  **exact cumulative balances** of the whole program, on `serve`'s real recursion.

It deliberately does **not** claim `Reverted ⟹ unchanged`: the real `serve` does
not roll back plain transfers (atomicity is the journaled outer frame's theorem,
`atom-spike`'s `theorem_atom1_*`). Stating only the honest `Applied` direction is
the point — it avoids the loop spike's implicit "atomic by clone-replay" framing.

The `Seq<u64>` computed-value wall is crossed with the same `Seq<Int>` ghost model
(`int_view` + `int_view_set` bridge), but the fold is **head-recursive over the
program** (matching `serve`'s recursion), so no `subsequence`/`fold_snoc` lemmas
are needed — simpler than the loop spike.

## Verify

```
cd contrib/nac-fv/nac-creusot-serve-fold-spike
eval $(opam env --switch=/home/saroupille/.local/share/creusot --set-switch)
export PATH=$PATH:$HOME/.cargo/bin:$HOME/.local/share/creusot/bin
timeout 1200 cargo creusot 2>&1 | tail -4
# → Proved (3 files) ✔
```

## Where this leaves the unification

Functional-success now holds: (1) on the real journaled-model **primitives**
(`atom-spike`'s `ledger_transfer`/`_with_fee`, exposed 2026-06-15); and (2) on
`serve`'s real **recurse-and-apply** structure (this spike). The last remaining
piece is folding through the `CracValToMich` **journaled** crossings
(`checkpoint`/`commit`/`revert`) — i.e. the functional fold composed with the
atomicity mechanism in one statement on the full `atom-spike` `serve`. That is the
deep end and a dedicated effort; this spike covers the plain-transfer serve
recursion faithfully.
