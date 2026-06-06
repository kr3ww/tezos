# Spike findings — option / union / list construction

**Result:** `Proved (3 files) ✔` — `exec_one ≡ step` for `NONE`, `SOME`, `LEFT`,
`RIGHT`, `NIL`, `CONS` (6 instructions).

## What this confirms

The `Box`-recursive value model (proven on `PAIR`) covers the **whole algebraic
value family** — options, unions and lists — with zero new machinery:
- `MVal` simply grows variants (`MNone`/`MSome`/`MLeft`/`MRight`/`MNil`/`MCons`),
  `model` grows one match arm each.
- `CONS` is a **recursive constructor** (`head :: tail`, a `Box` cons-list) — it
  proves exactly like `PAIR`; recursion through `Box` stays structurally
  decreasing, so the model needs no `#[variant]`.
- Again a *single* shared `proof_assert!` discharged all 6 arms.

## Coverage delta

- Instruction-class exemplars: **9/11** (adds options/unions/lists).
- Raw breadth: ~21 → **~27 / ~145 ≈ 19%**.
- Structural feasibility: **100%** (unchanged — no new primitive needed).

Remaining classes are both *host/collection boundary* work, each already validated:
domain ops (`TRANSFER`/`CONTRACT`/`SELF`, = host boundary) and map/set collection
ops (`MEM`/`GET`/`UPDATE`, = the `big_map` overlay recipe).
