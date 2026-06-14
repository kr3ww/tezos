# Creusot spike — M5: de-trust the map container boundary (repr-equivalence)

**Date:** 2026-06-14
**Assumption:** M5 (mir dashboard `#row-m5`) — "the abstract `FMap`/cons-list
container laws match `MichelsonList`/`BTreeMap`". In `mir-creusot-coll-spike` the
runtime map container (prod is `BTreeMap`-backed; `coll-spike`'s executable
stand-in is a `HashMap<i64,i64>`) has no creusot-std model, so the connection
real-container ↔ `FMap` is a **trusted boundary**: `Map::model()` is
`#[logic(opaque)]` (`dead`) and each of `empty`/`get`/`mem`/`update`/`size` is
`#[trusted]` with an `#[ensures]` *asserting* its effect on `model()`.

**Verdict:** `Proved (13 files) ✔` — **no `#[trusted]` attribute** in
`src/lib.rs`. **`SIZE` added 2026-06-14**, so **all five** `coll-spike` trusted
ops (`empty`/`get`/`mem`/`update`/`size`) are now de-trusted. The map laws are now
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
# → Proved (13 files) ✔
```

## What this de-trusts, and what remains

**De-trusted:** the `map` GET/MEM/UPDATE/EMPTY laws no longer rest on a trusted
opaque-model boundary — they are proven of a concrete persistent representation,
modulo only creusot-std's `FMap`/`Mapping` laws (its verified core, not M5).

**Faithfulness to `BTreeMap`:** the persistent log is observationally equivalent
to `BTreeMap` on `GET`/`MEM`/`UPDATE` — both denote a finite partial function;
`BTreeMap`'s ordering/balancing is unobservable through this interface. The log
is moreover the *more* faithful model of Michelson's **persistent** map values
(the runtime's mutable carrier — `BTreeMap` in prod — denotes the same finite
map; ordering is unobservable through these order-insensitive laws).

**`SIZE` — now PROVED (2026-06-14).** It counts live bindings (dedup mirrors
`BTreeMap::len`: a binding grows the count only if the key was not already live).
The `usize`-result wall — the live count's `usize` bound doesn't propagate through
an `Unbind` (whose tail can hold one more live key than the node) — is crossed by
bounding the **entry count** instead: `entries` (the number of `Bind`/`Unbind`
nodes) **strictly decreases** through the recursion, and `lemma_len_le_entries`
gives `model().len() ≤ entries`, so a memory-fits precondition `entries ≤
u64::MAX` carries over to the live count cleanly. So `s + 1` cannot overflow and
`s − 1` is guarded by `contains ⟹ len ≥ 1`.

**Remaining:** the `set` variant (`map` with `Unit` values) follows immediately;
the `cons-list ↔ MichelsonList` (list) half of M5 is **already non-trusted**
(`mir-creusot-adt-spike`). So M5's map container boundary is now **fully
de-trusted** (all five ops), and the list half was never a trust gap.
