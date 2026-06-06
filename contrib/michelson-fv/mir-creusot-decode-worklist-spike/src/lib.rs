//! **Axis-2 probe (Step C).** Totality of the ITERATIVE Micheline traversal — the
//! work-list that `decode_micheline` uses *specifically to avoid stack overflow*
//! ("Drive the decoder from an explicit worklist instead of Rust recursion, so
//! deeply nested input does not depend on call stack depth"). We model that
//! traversal as a counter of pending values (`expected`): a `Pair` node needs two
//! children (net +1), a `Leaf`/`Nil` closes one. The proven property is
//! **TOTALITY**: on ANY byte input the traversal is panic-free AND terminates —
//! i.e. no stack overflow, no hang. This is the guarantee the real rewrite
//! targets, here machine-checked. (Building the result tree + proving the
//! work-list equals the recursive denotation of slices 2d/2e is Step C.2.)
#![allow(unused)]
use creusot_std::prelude::*;

/// `traverse(b)` walks a flat Micheline-style encoding (tag 0 = Leaf + 1 value
/// byte, tag 2 = Nil, tag 1 = Pair = two children). Returns whether `b` is a
/// well-formed encoding that is fully consumed. The point is not the result but
/// that it ALWAYS returns (terminates) and never panics, for every input.
#[ensures(true)]
fn traverse(b: &[u8]) -> bool {
    let mut pos: usize = 0;
    let mut expected: usize = 1;
    let n = snapshot!(b@.len());
    #[invariant(pos@ <= b@.len())]
    #[invariant(b@.len() == *n)]
    #[invariant(expected@ <= pos@ + 1)]
    #[variant(b@.len() - pos@)]
    while expected > 0 {
        let tag = match b.get(pos) {
            Some(t) => *t,
            None => return false,
        };
        pos += 1;
        if tag == 0 {
            // Leaf: one value byte follows.
            if pos >= b.len() {
                return false;
            }
            pos += 1;
            expected -= 1;
        } else if tag == 2 {
            // Nil.
            expected -= 1;
        } else if tag == 1 {
            // Pair: consumes this slot, adds two children (net +1). On a real
            // `&[u8]` the slice length is `<= isize::MAX`, so `expected` (bounded
            // by the byte budget) can never reach `usize::MAX`; the checked add
            // makes that bound explicit to Creusot, which only knows
            // `len <= usize::MAX`. The overflow arm is unreachable for any real
            // slice, so returning here does not change observable behaviour.
            expected = match expected.checked_add(1) {
                Some(e) => e,
                None => return false,
            };
        } else {
            return false;
        }
    }
    pos == b.len()
}
