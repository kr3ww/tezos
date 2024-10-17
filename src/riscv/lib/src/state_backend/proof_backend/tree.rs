// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Module for tree utils like types, traversals.
//!
//! All the traversals implemented in this module should be the same to maintain consistency,
//! which is required for serialisation / deserialisation

use super::proof::MerkleProof;

/// Helper struct to facilitate the implementation of the iterator.
///
/// This struct holds the intermediary states between successive [`Iterator::next()`] calls.
pub struct TreeIterator<'a> {
    stack: Vec<&'a MerkleProof>,
}

impl<'a> TreeIterator<'a> {
    /// Create a [`TreeIterator`] by specifying the root of the tree.
    pub fn new(root: &'a MerkleProof) -> Self {
        Self { stack: vec![root] }
    }
}

/// Traverse the given [`self`] tree in a DFS order.
impl<'a> Iterator for TreeIterator<'a> {
    type Item = &'a MerkleProof;

    fn next(&mut self) -> Option<Self::Item> {
        // If stack is empty, then we finished iterating through the merkle proof tree
        let node = self.stack.pop()?;

        if let MerkleProof::Node(children) = node {
            self.stack.extend(children);
        }

        Some(node)
    }
}
