# Creusot spike — first batch of real Michelson instructions

**Date:** 2026-06-03
**From de-risking to realisation:** lift the actual `interpreter.rs` handler
logic for a representative batch and prove each `exec_one ≡ step` (the per-
instruction refinement, whole-interpreter by composition).

**Verdict:** `Proved (3 files) ✔`. `DROP`, `SWAP`, `CAR`, `CDR` — the real handler
logic — each proven to implement a reference `step` on the faithful
`Vec<Rc<TypedValue>>` stack.

## What's real
- `TypedValue` in its real shape (trimmed): `Int`, `Bool`, `Unit`,
  `Pair(Rc<Self>, Rc<Self>)`.
- The handler logic verbatim: `DROP` drops the top, `SWAP` exchanges the top two,
  `CAR`/`CDR` pop a `Pair` and push its left/right component.
- Each is proven `(^stack)@ == step(instr, stack@)` under a per-instruction `wf`
  precondition (enough operands; `CAR`/`CDR` need a `Pair` on top).

## Cost / observations
- Pure spec-composition: one `snapshot!` + one `ext_eq` hint per arm. No model
  bridge (the `Vec<Rc<TypedValue>>` stack models as `Seq<Rc<TypedValue>>`
  directly). Adding a data-movement instruction is **~5 lines** (a `step` clause,
  a `wf` clause, a `match` arm + 1 hint).
- These four only **move** existing `Rc` values. **Value-constructing**
  instructions (`PAIR`, `NIL`, `CONS`, `SOME`, comb ops) push a *new* value, which
  cannot be built via `Rc::new` in logic — they need a denotational value model
  (`MVal` = recursive logic mirror of `TypedValue`, `model(Rc<TypedValue>) -> MVal`).
  Mechanical, the natural next addition.
- **Arithmetic** instructions (`ADD`/`SUB`/`MUL` on `Int`/`Nat`) need `BigInt`/
  `BigUint` modelled `#[trusted]` (`DeepModel = Int`) — the bignum boundary recipe.

This confirms the realisation phase is **linear, mechanical breadth**: the
per-instruction pattern holds on real handlers; coverage grows one arm at a time.

## Reproduce
```bash
cd contrib/mir-creusot-batch-spike
eval $(opam env --switch=$HOME/.local/share/creusot --set-switch)
cargo creusot      # Proved (3 files) ✔
```
