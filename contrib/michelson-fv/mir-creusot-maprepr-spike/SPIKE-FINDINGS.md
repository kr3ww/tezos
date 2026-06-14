# Creusot spike — M5: de-trust the map container boundary (repr-equivalence)

**Date:** 2026-06-14
**Assumption:** M5 (mir dashboard `#row-m5`) — "the abstract `FMap`/cons-list
container laws match `MichelsonList`/`BTreeMap`". In `mir-creusot-coll-spike` the
runtime container (`BTreeMap`) has no creusot-std model, so the connection
real-container ↔ `FMap` is a **trusted boundary**: `Map::model()` is
`#[logic(opaque)]` (`dead`) and each of `empty`/`get`/`mem`/`update`/`size` is
`#[trusted]` with an `#[ensures]` *asserting* its effect on `model()`.

**Verdict:** `Proved (10 files) ✔` — **no `#[trusted]` attribute** in
`src/lib.rs` (the 8 textual matches are doc comments). The map laws are now
theorems about a faithful representation, not axioms.

## What is proved

Michelson maps are **persistent** values, so the faithful representation is a
persistent last-write-wins binding log — `PMap = Nil | Bind(k,v,rest) |
Unbind(k,rest)` (the same cons-list shape the dashboard uses for `Code`). On it:

- **`model()` is defined, not opaque** — folded into an `FMap` (head wins):
  `Bind ↦ rest.model().insert(k,v)`, `Unbind ↦ rest.model().remove(k)`.
- **`lookup` is the concrete front-scan semantics** (last-write-wins).
- **`lemma_lookup_eq_model`** proves `lookup(key) == model().get(key)` by
  structural induction, discharged from `FMap::insert`/`remove`'s
  `to_mapping().set` laws + `Mapping` set/get (creusot-std's verified core).
- **`empty`/`update`/`get`/`mem` are proved (NOT `#[trusted]`)** to satisfy
  exactly the `coll-spike` ensures: `update`'s model relation holds by
  construction of the fold; `get`'s executable recursion is proved equal to
  `lookup`, then the lemma lifts it to `model().get`.
- The **instruction laws** (`GET`/`MEM` after `UPDATE`/remove, `EMPTY`) are
  re-proved on this **non-trusted** boundary.

## Verify

```
cd contrib/michelson-fv/mir-creusot-maprepr-spike
eval $(opam env --switch=/home/saroupille/.local/share/creusot --set-switch)
export PATH=$PATH:$HOME/.cargo/bin:$HOME/.local/share/creusot/bin
timeout 1800 cargo creusot 2>&1 | tail -6
# → Proved (10 files) ✔
```

## What this de-trusts, and what remains

**De-trusted:** the `map` GET/MEM/UPDATE/EMPTY laws no longer rest on a trusted
opaque-model boundary — they are proven of a concrete persistent representation,
modulo only creusot-std's `FMap`/`Mapping` laws (its verified core, not M5).

**Faithfulness to `BTreeMap`:** the persistent log is observationally equivalent
to `BTreeMap` on `GET`/`MEM`/`UPDATE` — both denote a finite partial function;
`BTreeMap`'s ordering/balancing is unobservable through this interface. The log
is moreover the *more* faithful model of Michelson's **persistent** map values
(BTreeMap is the runtime's mutable carrier of the same semantics).

**Remaining (scoped out):** `SIZE` over a log needs distinct-live-key counting
(the log can carry shadowed/tombstoned entries); and the `set` variant
(`map` with `Unit` values) follows immediately. The `cons-list ↔ MichelsonList`
half of M5 (sequences) is the analogous, simpler de-trust. So M5 shrinks from "the
whole container boundary is trusted" to "SIZE counting + the list half remain".
