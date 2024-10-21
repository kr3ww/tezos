// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! Merkle trees used for proof generation by the PVM

#![allow(dead_code)]

use crate::state_backend::hash::{Hash, HashError, RootHashable, DIGEST_SIZE};

/// A variable-width Merkle tree with optional [`AccessInfo`] metadata for leaves.
/// Values of this type are produced by the proof-generating backend to capture
/// a snapshot of the machine state along with access information for leaves
/// which hold data that was used in a particular evaluation step.
#[derive(Debug)]
pub enum MerkleTree {
    Leaf(Hash, AccessInfo, Vec<u8>),
    Node(Hash, Vec<Self>),
}

impl MerkleTree {
    /// Get the root hash of a Merkle tree
    fn root_hash(&self) -> Hash {
        match self {
            Self::Node(hash, _) => *hash,
            Self::Leaf(hash, _, _) => *hash,
        }
    }

    /// Check the validity of the Merkle root by recomputing all hashes
    fn check_root_hash(&self) -> bool {
        let mut deque = std::collections::VecDeque::new();
        deque.push_back(self);

        while let Some(node) = deque.pop_front() {
            let is_valid_hash = match node {
                Self::Leaf(hash, _, data) => {
                    Hash::blake2b_hash_bytes(data).is_ok_and(|h| h == *hash)
                }
                Self::Node(hash, children) => {
                    // TODO RV-250: Instead of building the whole input and
                    // hashing it, we should use incremental hashing, which
                    // isn't currently supported in `tezos_crypto_rs`.
                    //
                    // Check the hash of this node and push children to deque to be checked
                    let mut hashes: Vec<u8> = Vec::with_capacity(DIGEST_SIZE * children.len());
                    children.iter().for_each(|child| {
                        deque.push_back(child);
                        hashes.extend_from_slice(child.root_hash().as_ref())
                    });
                    Hash::blake2b_hash_bytes(&hashes).is_ok_and(|h| h == *hash)
                }
            };
            if !is_valid_hash {
                return false;
            }
        }
        true
    }
}

/// Type of access associated with leaves in a [`MerkleTree`].
#[derive(Debug)]
pub enum AccessInfo {
    NoAccess,
    Read,
    Write,
    ReadWrite,
}

impl AccessInfo {
    pub fn from_bools(read: bool, write: bool) -> Self {
        match (read, write) {
            (false, false) => AccessInfo::NoAccess,
            (true, false) => AccessInfo::Read,
            (false, true) => AccessInfo::Write,
            (true, true) => AccessInfo::ReadWrite,
        }
    }
}

impl RootHashable for MerkleTree {
    fn hash(&self) -> Result<Hash, HashError> {
        Ok(self.root_hash())
    }
}

// TODO: RV-237 Ensure consistency between `RootHashable` and `Merkleisable`
// implementations
pub trait Merkleisable {
    /// Build the Merkle tree described by the layouat of the data.
    fn to_merkle_tree(&self) -> Result<MerkleTree, HashError>;
}

impl<T: Merkleisable> Merkleisable for [T] {
    fn to_merkle_tree(&self) -> Result<MerkleTree, HashError> {
        let mut children = Vec::with_capacity(self.len());

        self.iter().try_for_each(|e| {
            children.push(e.to_merkle_tree()?);
            Ok::<(), HashError>(())
        })?;

        Ok(MerkleTree::Node(children.hash()?, children))
    }
}

impl<T: Merkleisable> Merkleisable for Vec<T> {
    fn to_merkle_tree(&self) -> Result<MerkleTree, HashError> {
        let values: &[T] = self.as_ref();
        values.to_merkle_tree()
    }
}

impl<T: Merkleisable, const N: usize> Merkleisable for [T; N] {
    fn to_merkle_tree(&self) -> Result<MerkleTree, HashError> {
        self.as_ref().to_merkle_tree()
    }
}

macro_rules! impl_merkleisable_for_tuple {
    ($($name:ident),*) => {
        impl<$($name: Merkleisable),*> Merkleisable for ($($name,)*) {
            fn to_merkle_tree(&self) -> Result<MerkleTree, HashError> {
                #[allow(non_snake_case)]
                let ($($name,)*) = self;
                let children: Result<Vec<MerkleTree>, HashError> = [$($name.to_merkle_tree(),)*].into_iter().collect();
                let children = children?;
                Ok(MerkleTree::Node(children.hash()?, children))

            }
        }
    }
}

impl_merkleisable_for_tuple!(A, B);
impl_merkleisable_for_tuple!(A, B, C);
impl_merkleisable_for_tuple!(A, B, C, D);
impl_merkleisable_for_tuple!(A, B, C, D, E);
impl_merkleisable_for_tuple!(A, B, C, D, E, F);

#[cfg(test)]
mod tests {
    use super::{AccessInfo, MerkleTree, Merkleisable};
    use crate::state_backend::hash::{Hash, HashError, RootHashable};
    use proptest::prelude::*;

    impl Merkleisable for &Vec<u8> {
        fn to_merkle_tree(&self) -> Result<MerkleTree, HashError> {
            let hash = Hash::blake2b_hash_bytes(self)?;
            Ok(MerkleTree::Leaf(
                hash,
                AccessInfo::NoAccess,
                (*self).clone(),
            ))
        }
    }

    impl RootHashable for &Vec<u8> {
        fn hash(&self) -> Result<Hash, HashError> {
            Hash::blake2b_hash_bytes(self)
        }
    }

    #[test]
    fn test_merkle_tree() {
        proptest!(|
        (leaves in prop::collection::vec(
            prop::collection::vec(0u8..255, 0..100),
            6)
        )| {
            let state = ((&leaves[0], (&leaves[1], &leaves[2])), ((&leaves[3], &leaves[4]), &leaves[5]));
            let tree = state
                .to_merkle_tree()
                .expect("Error building Merkle tree");
            assert!(tree.check_root_hash());
            assert!(tree.root_hash() == state.hash()?);
        });
    }
}
