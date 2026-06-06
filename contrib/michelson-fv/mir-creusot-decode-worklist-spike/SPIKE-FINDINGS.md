# Spike: Axis-2 probe (Step C) — totality of the iterative Micheline traversal

**Result:** `Proved (traverse.coma) ✔` — the iterative traversal is **panic-free
and terminates on ANY byte input** (the no-stack-overflow / no-hang property).

## What this is

`decode_micheline` was deliberately rewritten "from an explicit worklist instead
of Rust recursion, so deeply nested input does not depend on call stack depth"
(commit *MIR/decoder: convert Micheline decoding to an iterative worklist*). The
property that rewrite *targets* is **totality**: terminate + never overflow the
stack, for every input. This spike models the traversal as a counter of pending
values (`Pair` needs two children → net +1; `Leaf`/`Nil` close one) over a
`while expected > 0` loop reading one tag per iteration, and machine-checks that
totality.

`traverse` is **not trusted**. The proven facts: panic-freedom (no out-of-bounds,
no arithmetic overflow) and termination (`#[variant(b.len() - pos)]`).

## What closed it

* loop invariants `pos <= n`, `b.len() == n` (snapshot), `expected <= pos + 1`
  (a `Pair` adds one pending value per byte consumed);
* `b.get(pos)` instead of `b[pos]` — indexing emitted an "index in bounds" VC that
  the guard didn't propagate; `get` returns `Option` and sidesteps it;
* `expected.checked_add(1)` instead of `expected += 1` — Creusot's slice model
  only knows `len <= usize::MAX` (not the real-Rust `len <= isize::MAX`), so it
  couldn't rule out `expected == usize::MAX` before the add. The checked add
  `return false`s on the (for a real `&[u8]`, unreachable) overflow: faithful, no
  behaviour change, keeps `traverse` non-trusted and termination intact.

## Verdict

The third Axis-2 prerequisite is validated: the **work-list architecture** (the
thing that killed the stack overflow) is **verifiable for totality**. Combined
with Step A (byte matching → patchable) and Step B (real loop termination), the
three prerequisites of the `decode_micheline` capstone are all green.

A small but real Creusot lesson: its slice-length model is `len <= usize::MAX`,
not `len <= isize::MAX`, so counter increments bounded only by the length need a
`checked_add` (or an extra fact) to prove overflow-freedom.

## How to verify

```sh
cd mir-creusot-decode-worklist-spike && cargo creusot   # -> Proved (traverse.coma) ✔
```
