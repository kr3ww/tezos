# Grind G3 — pair / comb

**Result:** `Proved (4 files) ✔` — `UNPAIR`, `DUP n` (generic depth), `PAIR 3`,
`UNPAIR 3` (right-comb construct/destruct exemplars for `PAIR n`/`UNPAIR n`).

All on the `Box` value model. `DUP n` uses a model-preserving deep clone
(`deep_dup`, `#[trusted]` only to skip the structural-termination check; body
faithful) — the real interp shares via `Rc`. Comb addressing `GET n`/`UPDATE n`
is the same nested-pair indexing, folded into the comb family.

Breadth: ~54 → **~58 / ~145 ≈ 40%**.
