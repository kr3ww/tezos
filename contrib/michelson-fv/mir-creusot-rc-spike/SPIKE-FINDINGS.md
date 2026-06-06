# Creusot spike — the `Rc<Value>` axis

**Date:** 2026-06-02
**Question:** the i64 Creusot spike (`../mir-creusot-spike`) left `Value` enum +
`Rc<Value>` on the stack untested. Does Creusot model the *faithful* MIR shape
`Vec<Rc<Value>>` (an enum behind an immutable `Rc`) without a rewrite?

**Verdict:** **yes, fully automatic.** `Proved (5 files) ✔`, 6 VCs discharged by
alt-ergo, **no manual lemmas, no representation change** — 96 lines total, 21 of
them spec.

## What was proven (all auto)
- `Stack(Vec<Rc<Value>>)` — the real MIR shape, with a `View` to `Seq<Rc<Value>>`.
- `push` / `pop` over `Rc<Value>` (functional specs).
- `exec_add` — the ADD handler: requires the two top **pointees** are `Int` and
  no overflow; ensures the new top is `Int` of their sum. Specs reference the
  pointee via `*x@`; the body matches through `Rc` deref (`&*a`).
- `demo_add` — concrete `PUSH 4 ; PUSH 7 ; ADD ⇒ Int 11`, proven by composing the
  specs (reasoning through `Rc::new`/deref + the enum match).

## Why it just works
Creusot's `creusot-std` models `Rc<T>` directly (the PDF's "branch 1 / immutable
Rc"):
- `Rc::new(v)` ⟹ `*result@ == v`  (the pointee model)
- `deref`/`as_ref` ⟹ `*result == *(*self)@`
- `clone` ⟹ `result == *self`  (Rc clone is observationally the inner value)

So an `Rc<Value>` is reasoned about as its pointee; the immutable sharing adds
**zero** proof burden. This is the sharpest contrast with the Aeneas → Coq route,
where the same `Rc` forced: model-as-identity (for strict positivity) *and* the
cons-list rewrites. Here the real `Rc<Value>`/`Vec` are verified in place.

## Caveat / scope
- `Value` here is `Int | Bool`; an **inductive** `Pair(Rc<Value>, Rc<Value>)`
  would test recursive `Rc` data (the MIR `TypedValue` shape). Expected to type
  fine in Creusot (no positivity constraint in SMT); the cost there is writing
  specs over recursive values, not the `Rc` itself.
- This still proves *local/functional* correctness (handler + concrete program);
  *general* interpreter-vs-denotation correctness has the same lemma cost as in
  the i64 spike (see `../mir-creusot-spike`).

## Reproduce
```bash
cd contrib/mir-creusot-rc-spike
eval $(opam env --switch=$HOME/.local/share/creusot --set-switch)
cargo creusot      # Proved (5 files) ✔
```
