# Creusot spike — per-instruction correctness of the interpreter

**Date:** 2026-06-02
**Question:** prove the interpreter correct **instruction by instruction** — each
handler implements the reference Michelson semantics for its instruction — rather
than one monolithic proof. This is the realistic methodology for the real MIR
(~150 instructions: prove each once, get the loop for free).

**Verdict:** `Proved (6 files) ✔`. Each of 5 instructions (`Push`, `Add`, `Dup`,
`Drop`, `Swap`) is proven to implement a per-instruction reference `step`, on the
**faithful `Vec<Rc<Value>>` stack**; whole-interpreter correctness (`run ≡ denote`)
then follows **from** the per-instruction lemma by composition. 193 lines, 37
spec/proof.

## The structure (this is the methodology that scales)

```
step(instr, S)                         -- per-instruction reference semantics (logic)
wf(instr, S)                           -- per-instruction precondition (operands, no overflow)

Stack::exec_one(&mut self, instr):     -- the interpreter's dispatch (one match)
    #[requires(wf(instr, model(self)))]
    #[ensures(model(after) == step(instr, model(before)))]   <-- per-instruction correctness

denote = fold step                     -- whole-program reference
run    = loop exec_one
    #[ensures(model(result) == denote(prog, empty))]         <-- follows by composition
```

- **Each `match` arm of `exec_one` is one instruction's refinement proof.** Adding
  an instruction = one `step`/`wf` clause + one arm + a couple of model-bridge
  hints. Linear in the instruction set, fully modular.
- **`run`'s proof is now cheap** (closed first try): the per-instruction lemma
  abstracts each iteration to `model := step(instr, model)`, which the
  "remaining-work" loop invariant matches by one `denote` unfold. So the loop
  correctness genuinely comes *for free* from the per-instruction lemmas — the
  whole point of doing it instruction-by-instruction.

## What the proofs needed
- Specs over the real `Vec<Rc<Value>>` via `@`/prophecy `^`, the `Rc` pointee via
  `*x@` (Creusot models `Rc` natively — `clone == *self`, used in `Dup`).
- Per-arm `proof_assert!(model(after).ext_eq(step(...)))` model-bridge hints
  (`push_back`/`subsequence`/`Rc::new` pointee), plus the i64↔Int sum for `Add`.
- All discharged by alt-ergo/z3/cvc5 automatically.

## Why this is the right shape for the real MIR
- **Modular & incremental:** the ~150 Michelson instructions are proven one at a
  time against the reference `step` (the Mi-Cho-Coq / OCaml semantics), each in
  isolation; coverage grows instruction by instruction and the whole-interpreter
  refinement is a corollary (composition, proven once).
- **Localises the hard cases:** an instruction with a tricky handler (e.g. `MAP`,
  `ITER`, `EXEC`) is a single self-contained obligation — and if SMT can't close
  it, *that one* can be discharged to Coq without touching the rest.
- **Faithful representation:** the real `Vec` stack and `Rc<Value>` values are
  verified in place — no rewrite (the cost that hit the Aeneas/Coq route).

`Value` is `Int`-only here for a clean reference; more variants (`Bool`, an
inductive `Pair(Rc<Value>,Rc<Value>)`) are an orthogonal extension — they add
case analysis to `step`/`exec_one`, not a new difficulty in the `Rc`/loop layer.

## Reproduce
```bash
cd contrib/mir-creusot-step-spike
eval $(opam env --switch=$HOME/.local/share/creusot --set-switch)
cargo creusot      # Proved (6 files) ✔
```
