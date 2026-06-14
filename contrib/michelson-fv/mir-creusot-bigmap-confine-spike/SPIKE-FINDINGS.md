# Creusot spike — H3 / A18: the sole durable write is confined to the big-map region

**Date:** 2026-06-14
**Question:** A18's hard half (cap-extraction) — does the interpreter's durable
footprint stay inside the big-map region? Reading the real interpreter refined
the picture: even `Update::BigMap` (`interpreter.rs:2665`) doesn't write durable
storage during the opcode — `map.update` mutates the in-memory **overlay** on the
stack value. The **only** durable write of an execution is the end-of-run flush
`dump_big_map_updates` (`:292`) via `CtxTrait::lazy_storage` (`context.rs:436`,
the sole `&mut` durable writer). So A18 reduces to: that flush writes only inside
the big-map region.

**Verdict:** `Proved ✔`.

## What is proved
`dump(durable, overlay, base, len)` flushes each overlay entry `(off, val)` to
the cell `base + off` inside the big-map region `[base, base+len)`. Theorem:

```rust
#[ensures(forall<i> 0 <= i && i < durable@.len()
          && (i < base@ || i >= base@ + len@)
          ==> (^durable)@[i] == durable@[i])]   // OUTSIDE the region: untouched
```

i.e. **every durable cell outside the big-map region is unchanged** — the flush's
durable footprint is contained in the region. Together with
`mir-creusot-transfer-effect-spike` (TRANSFER_TOKENS writes no durable cell at
all), this is the substance of A18's cap-extraction: the interpreter touches
durable storage only via this region-confined flush.

## Scope (Tier B) & what remains
The durable store is a flat cell vector; the big-map region is an index range
standing for the big-map subtree paths (real: `/tez/...` durable paths under the
big-map root). Remaining for full A18: wire this to the real `dump_big_map_updates`
+ `interpret` (MIR-UNIFY, Tier A — blocked on the Creusot ICE), and the
`CtxTrait` method classification (currently review). `CREATE_CONTRACT` (KT1
derivation) is the remaining effectful opcode for H3.
