# Spike findings — map / set collection instructions

**Result:** `Proved (6 files) ✔` — `EMPTY_MAP`/`GET`/`MEM`/`UPDATE`/`SIZE`
(and the `set` variants, which are `map` with `Unit` values), with the
instruction *laws* proven **non-trusted** on top of the container boundary.

## Structure (= big_map recipe)

- The runtime container (`BTreeMap`/`HashMap`) has no creusot-std model, so each
  *operation* (`empty`/`mem`/`get`/`size`/`update`) is `#[trusted]` with an
  `#[ensures]` stated against the `FMap` logic model — the same trusted-boundary
  recipe proven on `big_map`.
- On top, the **laws are ordinary proofs** (no `#[trusted]`):
  `GET`/`MEM` after `UPDATE(Some)`, after `UPDATE(None)`, `GET`/`SIZE` of
  `EMPTY_MAP`, and `SIZE` grows by one on a fresh-key insert. SMT discharges them
  straight from the `FMap` axioms (`insert`/`remove`/`contains`/`len`).

## Gotchas

- A method named `size` collides with field-access syntax `m.size@` in pearlite —
  spec the model directly (`m.model().len()`), not the method.
- Logic contexts can't call program methods (`m.mem(k)` in `#[requires]`) — use the
  model (`m.model().contains(k@)`).
- The opaque model is `#[logic(opaque)] { dead }`, not `#[logic] #[trusted]`.

## Coverage delta

- Instruction-class exemplars: **10/11** (adds map/set collections).
- Raw breadth: ~27 → **~33 / ~145 ≈ 23%**.
- Structural feasibility: **100%** (the boundary is the already-proven `big_map`
  recipe). Only **domain/host ops** remain as a class — also a host boundary.
