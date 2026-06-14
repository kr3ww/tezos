//! Creusot spike — **H3 / A18 cap-extraction: the SOLE durable write is confined
//! to the big-map region** (audit 2026-06-14).
//!
//! Reading the real interpreter (`mir/src/interpreter.rs`) refines the audit's
//! H3/A18 picture: even `Update::BigMap` (`:2665`) does **not** write durable
//! storage during the opcode — `map.update(key, val)` mutates the big-map's
//! **in-memory overlay** (the diff carried on the stack value). The **only**
//! durable write of a whole execution is the end-of-run flush
//! `dump_big_map_updates` (`:292`), via `CtxTrait::lazy_storage` (`context.rs:436`,
//! the sole `&mut` durable writer). So A18's load-bearing claim is precisely:
//! **that flush writes only inside the big-map region** — the interpreter's
//! durable footprint ⊆ that region.
//!
//! This spike proves exactly that. `dump` writes each overlay entry into the
//! big-map region `[base, base+len)` of the durable store; the theorem is that
//! **every cell OUTSIDE the region is unchanged** — the durable footprint is
//! confined to the big-map region, no other durable location is touched. This is
//! the substance of A18's hard half (cap-extraction) for the one opcode path
//! that reaches durable storage. (Tier B: durable store as a flat cell vector,
//! the region as an index range standing for the big-map subtree paths.)

use creusot_std::prelude::*;

/// Flush the big-map overlay to durable storage. Each `(off, val)` writes the
/// cell at `base + off` inside the big-map region `[base, base+len)`. Faithful
/// shape of `dump_big_map_updates`: the only durable writer of an execution.
///
/// **Confinement theorem:** every durable cell **outside** `[base, base+len)` is
/// unchanged — the flush's footprint is contained in the big-map region.
#[requires(base@ + len@ <= durable@.len())]
#[requires(forall<k: Int> 0 <= k && k < overlay@.len() ==> (overlay@[k]).0@ < len@)]
#[ensures((^durable)@.len() == durable@.len())]
#[ensures(forall<i: Int> 0 <= i && i < durable@.len()
          && (i < base@ || i >= base@ + len@)
          ==> (^durable)@[i] == durable@[i])] // OUTSIDE the region: untouched
pub fn dump(durable: &mut Vec<i64>, overlay: &[(usize, i64)], base: usize, len: usize) {
    let old = snapshot!(durable@);
    let mut k = 0;
    #[invariant(durable@.len() == old.len())]
    #[invariant(forall<i: Int> 0 <= i && i < durable@.len()
                && (i < base@ || i >= base@ + len@)
                ==> durable@[i] == old[i])]
    while k < overlay.len() {
        let (off, val) = overlay[k];
        durable[base + off] = val; // write inside the region: base + off < base + len
        k += 1;
    }
    let _ = old;
}
