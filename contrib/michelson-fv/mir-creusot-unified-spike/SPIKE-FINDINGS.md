# Unified Michelson interpreter — the consolidation

**Result:** `Proved (7 files) ✔` — ONE `interp`/`denote`/`safe` proving
**`interp ≡ denote` over the whole program**, combining straight-line opcodes and
control flow:

- straight-line `Op` (`DROP`/`SWAP`/`PUSH`/`PAIR`/`CAR`/`CDR`) → `exec_one(stack, op)`,
  proven `exec_one ≡ step(op)` (one unified per-instruction refinement);
- control (`IF`/`LOOP`/`DIP`) → recursion of `interp` (G5 branch + G14 loop patterns).

**The composition is the point:** `exec_one ≡ step` (per straight-line op) **+** the
control-flow recursion **⟹** `interp ≡ denote`. The interpreter's `Simple(op)` arm
just calls `exec_one`, whose `#[ensures]` (`(^stack)@ == step(op, old)`) lines up with
`denote`'s `Simple(op)` arm (`step(op, stk)`), so the whole-program equality follows.

## Growing it

Adding an opcode is now mechanical:
- a straight-line opcode = one `step` clause + one `wf` clause + one `exec_one` arm
  (the exact shape proven ~115× across G1–G15);
- a control opcode = one `denote`/`safe`/`interp` arm (the G5/G14 shape).

No new structural work — the skeleton carries the proof obligations. The remaining
ISA is grafted as arms onto this single interpreter.

## Status of "consolidation"

Previously: `exec_one ≡ step` proven per-instruction in *separate* spikes (different
value subsets), and `interp ≡ denote` proven for *small* instruction sets (G5, G14,
fuelcorrect). **Now unified:** one interpreter, one `Value` type, one `interp ≡ denote`
theorem, with both kinds of opcode composed. This is the integration point the
per-instruction proofs were building toward.
