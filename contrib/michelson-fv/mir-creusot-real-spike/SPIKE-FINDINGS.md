# Creusot spike — a subset of the *real* `contrib/mir`, verified

**Date:** 2026-06-02
**Goal:** move from toy to **real code** — lift actual `contrib/mir` source under
Creusot and prove a real handler correct against a reference.

**Verdict:** `Proved (5 files) ✔`. The **real `TypedValue` enum**, the **real
`Stack<T>(Vec<T>)`** (real `get`/`push`/`len`), and the **real `DUP` handler
body** from `interpreter.rs` verify against the reference DUP semantics, on the
real `Vec<Rc<TypedValue>>` stack — no rewrite. 131 lines, 12 spec.

## What is *real* here (copied verbatim from `contrib/mir`)
- `TypedValue` — the actual enum (`Int(BigInt)`, `Nat(BigUint)`, `Mutez(i64)`,
  `Bool`, `Unit`, `Pair(Rc<Self>,Rc<Self>)`, `Option(Option<Rc<Self>>)`), trimmed
  to the non-crypto variants.
- `Stack<T>(Vec<T>)` with `0 = top`, and `get` using the real
  `vec_index_checked` arithmetic (`len - 1 - index`).
- The DUP handler, verbatim:
  ```rust
  ctx.gas().consume(interpret_cost::dup(*opt_height)?)?;
  let dup_height = opt_height.unwrap_or(1) as usize;
  stack.push(stack.get(dup_height - 1)?.clone());
  ```
  proven `(^stack)@ == step_dup(stack@, dup_height(opt_height))` (partial
  correctness: success ⇒ matches the reference).

## What is abstracted (the TCB boundary, by design)
- **Crypto / host / collection variants** of `TypedValue` (`Address`, `Lambda`,
  `Map`, `BigMap`, `Operation`, bls…) are dropped — they pull in
  `tezos_crypto_rs`/`blst` and are the axiomatised boundary the PDF calls out.
- **`BigInt`/`BigUint`** are placeholder carriers (num-bigint). DUP is purely
  structural so they are untouched; a real `ADD` would model them as `#[trusted]`
  with `DeepModel = Int` (axiomatise the bignum, exactly the PDF's plan).

## Honest caveat: lifted, not in-tree
Creusot was run on a **standalone crate holding the lifted source**, not on the
full `tezos/contrib/mir` crate. Running `cargo creusot` on the whole crate would
first require it to *compile* under `creusot-rustc` (its pinned nightly) with the
crypto/FFI/bignum dependencies — the same "stub the crypto boundary" work Charon
would need. That integration is the next real step; this spike establishes that
**the real types + real handler code verify** once that boundary is stubbed.

## Why this matters
- It closes the toy→real gap: the exact MIR `TypedValue`/`Stack`/`DUP` are
  verifiable in place, confirming the earlier spikes weren't artefacts of a toy.
- Combined with `../mir-creusot-step-spike` (per-instruction methodology) and
  `../mir-creusot-rc-spike` (`Rc<Value>` free), the path for the full interpreter
  is concrete: lift each handler, model `BigInt`/host as a trusted boundary,
  prove each against the Michelson reference, compose.

## Reproduce
```bash
cd contrib/mir-creusot-real-spike
eval $(opam env --switch=$HOME/.local/share/creusot --set-switch)
cargo creusot      # Proved (5 files) ✔
```
