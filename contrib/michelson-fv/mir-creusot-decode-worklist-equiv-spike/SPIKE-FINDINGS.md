# Spike: Step C.2 — the capstone, work-list ≡ recursive denotation

**Result:** `Proved (14 files) ✔` — the defunctionalised work-list machine
computes **exactly** what the recursive descent computes.

## What this is

The real `decode_micheline` replaced recursive descent with an explicit work-list
(to avoid stack overflow). That rewrite is only *correct* if the work-list yields
the same result as the recursion it replaced. This spike proves that equivalence,
at the logic level (no imperative/prophecy plumbing — Steps A/B/C already showed
the plumbing translates), for a binary Micheline tree:

* `dec(fuel, b)` — recursive descent: parse one value, return `(value, remainder)`.
* `run(fuel, mode, stack, b)` — a two-mode stack machine (`Parse` / `Deliver`),
  a **single** recursion (mode is in the state, so no mutual recursion — which
  this Creusot build rejects), `Frame = PW0 | PW1(left)` modelling a `Pair`
  awaiting its children.

**Capstone theorem** (`theorem_equiv`):
```
dec(fd, b) = Some((v, b2))  ⟹  run(rf(fd), Parse, [], b) = Some((v, b2))
```
i.e. the work-list from an empty stack produces the same `(value, remainder)` as
`dec`. Nothing is `#[trusted]`; `dec`/`run`/`Mich`/`Frame`/`Mode` are the bare
model definitions.

## The proof (the driver pattern, with a twist)

* **Fuel monotonicity** `lemma_mono_dec` / `lemma_mono_run` — the backbone (a
  succeeding result is stable under more fuel).
* **Simulation lemma** `lemma_sim` (the crux): *parsing one value with a pending
  stack = decode one value, then deliver it through the stack.* Proven by
  induction mirroring `dec`; the `Pair` case applies the IH twice (left child,
  then right child) and stitches the two `Deliver` transitions.

**The instructive finding (corrected fuel):** the first attempt used run-fuel
`2*fd`. That is **false** — a binary tree of depth `fd` has up to `2^fd` nodes,
each costing O(1) run steps, so the work-list can need **exponentially** more
steps than `dec`'s depth-fuel `fd`. The proof was closed with **exact cost
accounting**: a `cost(fd,b)` logic function (`Leaf → 1`, `Pair → cl+cr+3`) giving
the exact run-step count, and an exponential budget `rf(fd)` (`rf(1)=4`,
`rf(fd)=2·rf(fd-1)+4`) with `cost(fd,b) < rf(fd)`. Exact accounting removes all
`lemma_mono_run` bridging in `lemma_sim`. (Honest note: this exponential gap is
between *depth*-fuel and *step*-count of the models; the real decoder is bounded
by *bytes*, which are linear in node count — the model's `fuel` is a proof device,
not the real resource bound.)

## Significance

This is the deepest piece of the whole serialiser effort — the loop-invariant
*content* of the real `decode_micheline` capstone (relating the imperative frame
stack to the recursive denotation), isolated and machine-checked. Together with:

* the **algorithm** proved faithfully (slices 1–2e, 61 files: integers → strings/
  annotations → nested variable-arity trees),
* the **three Axis-2 prerequisites** on real/faithful code — byte matching
  (Step A, real `validate_ann`), loop termination (Step B, real `decode_int`),
  work-list totality (Step C),

the decode-side story is: the recursive *spec* (`dec`), the work-list *machine*
(`run`), and their *equivalence* are all proven. What remains for the full real
capstone is to wire this equivalence as the loop invariant of the actual
`decode_micheline` (`Vec<DecFrame>` + `SmallVec` accumulators + arena/lifetimes)
— the imperative refinement on top of this verified denotational core.

## How to verify

```sh
cd mir-creusot-decode-worklist-equiv-spike && cargo creusot   # -> Proved (14 files) ✔
```
