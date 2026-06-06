# Spike findings — arithmetic (`ADD`/`SUB`/`MUL`) + bignum boundary

**Result:** `Proved (6 files) ✔` — `exec_one ≡ step` for `ADD`/`SUB`/`MUL` against
*mathematical* `Int` arithmetic, on the real value type (`Int(Mint)`, `Pair(Box,
Box)`). The **last modelling unknown** of the interpreter.

## Why arithmetic was the last unknown

Michelson `int`/`nat` are **unbounded** — the runtime uses `num_bigint::BigInt`.
So arithmetic needed (a) a model of a bignum as a mathematical `Int`, and (b)
*constructing* a new int value (the leaf-level analogue of the `PAIR` construction
problem). Both are now settled.

## The bignum boundary (recipe, = bls)

- `Mint` (stand-in for `BigInt`) is a `#[trusted]` type; its logical value is
  `val(m): Int`, abstract.
- `add`/`sub`/`mul` are `#[trusted]` with **assumed** postconditions
  `val(result) == val(self) ± val(other)` — the axioms. The `i128` body exists only
  so the spike runs; the real `BigInt` satisfies the axioms exactly (no overflow).

This is the same trusted-boundary pattern already validated on `bls` — now applied
to the numeric leaf. No new TCB machinery.

## Recursive value model now available (via `Box`)

A recursive logic mirror `model(TypedValue) -> MVal` (mapping the `Mint` leaf to
`Int`) **is accepted** when the value type is `Box`-recursive: recursion through
`Box` is structurally decreasing, so no `#[variant]` / `WellFounded` is needed
(unlike the `Rc` version, which is rejected). Confirmed by a standalone probe, then
used here. This is what lets `step_add` produce `MInt(val(a) + val(b))` while the
executable handler re-wraps the bignum result.

## Coverage consequence

With arithmetic done, **every modelling primitive the interpreter needs now has a
worked, proven recipe**:

| Primitive | Recipe | Status |
|---|---|---|
| Stack moves | `Seq` ops | ✅ |
| Value construction (pairs, options, unions, lists) | `Box`-recursive value model | ✅ |
| Recursion / control flow | fuel + `interp ≡ denote` | ✅ |
| Crypto | `#[trusted]` opaque + axioms | ✅ |
| Bignum / arithmetic | `#[trusted]` `val: Int` + axioms | ✅ |
| Host / storage / `big_map` | abstract host map + overlay | ✅ |

What remains is **pure breadth** — typing out the ~140 instruction arms against
the Michelson reference, each landing in one of these proven recipes. No open
*feasibility* question is left.
