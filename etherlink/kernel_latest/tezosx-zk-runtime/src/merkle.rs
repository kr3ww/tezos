// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! Incremental append-only Merkle accumulator — the cryptographic core of the
//! A' tree primitive.
//!
//! `hash_merkle(a, b) = BLAKE2S(personal "mrklSP__", a ‖ b)` truncated to 251
//! bits (`out[31] &= 0x07`), matching `tzel-core` (`core/src/lib.rs:208`) and
//! the golden-vectored LIGO mirror `merkle.mligo`. The incremental frontier
//! append is the kernel `append_note` walk — O(DEPTH) per leaf, vs the
//! full-tree recompute — and produces the same root.

pub const DEPTH: usize = 48;
pub type Node = [u8; 32];
pub const ZERO: Node = [0u8; 32];

const MRKL_PERSO: &[u8; 8] = b"mrklSP__";

/// `BLAKE2S(perso "mrklSP__", a ‖ b)`, 251-bit truncated.
pub fn hash_merkle(a: &Node, b: &Node) -> Node {
    let mut buf = [0u8; 64];
    buf[..32].copy_from_slice(a);
    buf[32..].copy_from_slice(b);
    let digest = blake2s_simd::Params::new()
        .hash_length(32)
        .personal(MRKL_PERSO)
        .hash(&buf);
    let mut out = ZERO;
    out.copy_from_slice(digest.as_bytes());
    out[31] &= 0x07;
    out
}

/// `zero_hashes[0..=DEPTH]`: `z[0] = ZERO`, `z[i+1] = hash_merkle(z[i], z[i])`.
/// `z[DEPTH]` is the empty-tree root.
pub fn zero_hashes() -> [Node; DEPTH + 1] {
    let mut z = [ZERO; DEPTH + 1];
    let mut i = 0;
    while i < DEPTH {
        z[i + 1] = hash_merkle(&z[i], &z[i]);
        i += 1;
    }
    z
}

/// Append one leaf at position `count` to the incremental `frontier` (the
/// pending left-sibling per level). Mutates `frontier`, returns the new root.
/// Mirrors kernel `append_note` / `merkle.mligo` `append_one`.
pub fn append_one(
    frontier: &mut [Node; DEPTH],
    count: u64,
    leaf: Node,
    zero: &[Node; DEPTH + 1],
) -> Node {
    let mut current = leaf;
    let mut index = count;
    for (level, slot) in frontier.iter_mut().enumerate() {
        if index & 1 == 0 {
            *slot = current;
            current = hash_merkle(&current, &zero[level]);
        } else {
            current = hash_merkle(slot, &current);
        }
        index >>= 1;
    }
    current
}

#[cfg(test)]
mod tests {
    use super::*;

    // Golden vectors from merkle.mligo / the Rust kernel reference
    // (DEPTH=48, cm = [0x..01, 0x..02, 0x..03]).
    const GOLDEN_EMPTY_ROOT: &str =
        "e8b9679e792c563f2c2be996e164aba5be471480fd46e63cfacd855d87dccf02";
    const GOLDEN_FINAL_ROOT: &str =
        "f1c88c5d2b04434a792962ad6ad8f949a9640bc924526248c33e3c013d80d200";

    fn leaf(n: u8) -> Node {
        let mut x = ZERO;
        x[31] = n;
        x
    }

    #[test]
    fn empty_root_matches_golden() {
        let z = zero_hashes();
        assert_eq!(hex::encode(z[DEPTH]), GOLDEN_EMPTY_ROOT);
    }

    #[test]
    fn append_three_matches_golden() {
        let z = zero_hashes();
        let mut frontier = [ZERO; DEPTH];
        let mut root = ZERO;
        for (i, n) in [1u8, 2, 3].into_iter().enumerate() {
            root = append_one(&mut frontier, i as u64, leaf(n), &z);
        }
        assert_eq!(hex::encode(root), GOLDEN_FINAL_ROOT);
    }
}
