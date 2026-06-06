# Creusot spike — `big_map` overlay + lazy-storage (host) semantics

**Date:** 2026-06-03
**Question:** the last non-trivial *host* dimension. MIR's `BigMap` is lazy-loaded:
an `id` into on-chain storage + an in-memory **overlay**
(`BTreeMap<Key, Option<Value>>`) carrying a diff (`Some(v)`=set, `None`=delete,
absent=unchanged → read through to storage). `GET` checks the overlay first,
`UPDATE` records into it. Can the stateful host + overlay shadowing be verified?

**Verdict:** `Proved ✔`. We model the lazy storage as an **abstract host map**
(a trait with a logic `host()` view) and the overlay as a map, and prove
**overlay-shadowing correctness**: `update_then_get(bm, host, key, value) == value`
**for all hosts**. 81 lines.

## Structure
```rust
trait Storage { #[logic] fn host(self) -> Mapping<Int, Option<i64>>;
                #[ensures(result == self.host().get(key@))] fn get(&self, key:i64) -> Option<i64>; }

#[logic] fn lookup(ov: FMap<Int,Option<i64>>, host: Mapping<Int,Option<i64>>, k: Int) -> Option<i64>
  = match ov.get(k) { Some(opt) => opt, None => host.get(k) }   // overlay shadows host

impl BigMap {                       // overlay: HashMap<i64, Option<i64>>
  #[ensures(result == lookup(self.overlay@, host.host(), key@))]      fn get(..)    // GET
  #[ensures((^self).overlay@ == self.overlay@.insert(key@, value))]   fn update(..) // UPDATE
}
#[ensures(result == value)] fn update_then_get(..)   // PROVEN
```

## Findings (for the team)
- **creusot-std ships no `BTreeMap` model**, and does *not* spec `HashMap::get/insert`
  (only iterators). So the map type is a **trusted boundary**: either write
  `extern_spec`s for it, or (as here) mark `get`/`update` `#[trusted]` with their
  `FMap`-based specs. `HashMap::get<Q: Borrow<Q>>` is generic in the borrowed key,
  which makes its `extern_spec` fiddly — the trusted-wrapper route is cleaner.
  This is the same kind of boundary work as `bls`/bignum.
- Given that boundary, the **overlay-shadowing semantics is clean to prove** on
  top of the `FMap` model — the novel part (stateful host + diff) is verifiable.
- The host (lazy storage) is an **abstract `Mapping`** behind a trait — exactly
  the "context as an abstract parametric interface" pattern; instructions are
  proven *relative* to it, and its fidelity to on-chain storage is a separate
  (conformance-tested) concern.
- Keys/values are `i64` here; real `TypedValue` keys add case analysis to
  `lookup`/the value model, not a new difficulty. `BTreeMap`'s `Ord`-ordering is
  irrelevant to the map *semantics* proven here.

## Reproduce
```bash
cd contrib/mir-creusot-bigmap-spike
eval $(opam env --switch=$HOME/.local/share/creusot --set-switch)
cargo creusot      # Proved ✔
```
