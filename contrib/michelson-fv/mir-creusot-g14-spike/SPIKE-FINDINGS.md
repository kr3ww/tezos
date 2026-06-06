# Grind G14 — LOOP (loop control flow)

**Result:** `Proved (6 files) ✔` — `LOOP body` proven `interp ≡ denote` for every
`safe` program: a while-loop that re-enters until the boolean on top is false.

The loop counterpart to G5's branching — the last structurally-distinct control-flow
shape. `LOOP_LEFT`/`ITER`/`MAP` are the same data-driven re-entry.

## Key findings

- **Creusot forbids mutually recursive *logic* functions.** A `loop_denote`/`denote`
  pair is rejected. Fix: inline the loop into a single self-recursive `denote`, whose
  continuation after one body run is `denote(loop_of(body), …)` — `denote` calling
  itself on a rebuilt one-instruction loop. `loop_of(body) = { LOOP body }` is a
  logic abbreviation used identically in `denote`, `safe`, and `interp_loop`'s
  contract, so no cross-form `Box` identity is ever required.
- **Executable mutual recursion is allowed** — `interp`/`interp_loop` mirror the
  logic. `interp_loop` takes `body: &Code` and never rebuilds a `Code` value (an
  earlier rebuild-with-clone version stalled at 27/28 on a `Box`-transparency goal).
- **Fuel alignment:** `interp` must call `interp_loop` at the *same* `fuel`, because
  the loop result is `denote(fuel, loop_of(body), ·)` (not `fuel-1`); the loop-safety
  precondition is asserted from the one-step unfold of `safe`.

**Validates:** unbounded looping with re-entry computes exactly the Michelson
denotation — the full control-flow story (branch + loop) is now machine-checked.

Breadth: ~112 → **~113 / ~145 ≈ 78%** (LOOP now proven exact, not folded).
