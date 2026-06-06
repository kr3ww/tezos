# Spike findings — value-constructing instructions (`PAIR`/`CAR`/`CDR`)

**Result:** `Proved (3 files) ✔` — `exec_one ≡ step` for `PAIR` (constructs a new
value), `CAR`, `CDR`.

## The problem this unblocks

The batch spike (`../mir-creusot-batch-spike`) covered only *value-moving*
instructions, because value-*constructing* ones (`PAIR`, `NIL`, `CONS`, `SOME`, …)
push a **new** value, and with `TypedValue::Pair(Rc<..>, Rc<..>)` that value
cannot be built in logic — `Rc::new` is a *program* function, unusable in
`pearlite!`. So `step_pair` could not express the pushed result.

## What didn't work — recursive `MVal` model

First attempt: a denotational logic mirror `MVal = MInt | MBool | MUnit |
MPair(Box<MVal>, Box<MVal>)` with `model(Rc<TypedValue>) -> MVal` recursing
through the `Rc`s. **Rejected:**

- `#[variant(*v@)]` ⇒ `TypedValue: WellFounded is not satisfied` — creusot-std
  ships `WellFounded` only for `Int`/primitives/`&T`/`Box<T>`/tuples; no derive,
  none for an `Rc`-recursive ADT.
- No `#[variant]` ⇒ *"Recursive logic function without a `#[variant]` clause or a
  structurally decreasing argument"* — the `Rc` deref (`*v@`) hides the structural
  decrease, so Creusot can't see `l`/`r` as subterms of `v`.
- `#[trusted]` does **not** waive the recursion-termination check for a logic fn.

## What worked — model the value with `Box`, not `Rc`

Represent the recursive value type with **`Box`** instead of `Rc`:

```rust
pub enum TypedValue { Int(i64), Bool(bool), Unit, Pair(Box<TypedValue>, Box<TypedValue>) }
```

Then:
- `Box::new` **is** allowed in logic, so `step_pair` builds the result directly:
  `s.subseq(0, n-2).push_back(Pair(Box::new(s[n-1]), Box::new(s[n-2])))`.
- `Box` recursion passes Creusot's positivity (same `Box(_) => Ok` as `Snapshot`).
- The stack models as `Seq<TypedValue>` **directly** — no `MVal`, no `model`
  bridge, no recursive logic function at all.

Each instruction is then the usual one-`snapshot!` + one-`ext_eq`-hint arm.

## Soundness of `Box`-for-`Rc`

`Rc<T>` in MIR is an *immutable-sharing* optimisation (cheap `DUP`/structural
sharing); the values it points to are never mutated. For the *semantics* of the
instructions, `Rc<T> ≡ Box<T>` — exactly the identity-erasure the Aeneas/Coq
route also performs (`Rc` modelled as identity for strict positivity). So the
verification model uses `Box`; the runtime keeps `Rc` for performance. This is
the **PDF's "branch 1"** representation choice, now confirmed on both routes.

## Consequence for breadth

Value-constructing instructions are **not** a separate structural difficulty once
the value type is `Box`-recursive: `NIL`/`CONS` (lists), `SOME`/`NONE` (options),
`LEFT`/`RIGHT` (or), `PAIR`/`UNPAIR`, comb `PAIR n`/`UNPAIR n` are all the same
~5-line arm. The only remaining family with genuinely new modelling is
**arithmetic** (`ADD`/`SUB`/`MUL`): `BigInt`/`BigUint` as a `#[trusted]`
`DeepModel = Int` boundary (the bls/bignum recipe, already validated).
