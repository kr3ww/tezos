// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

// TODO: RV-271 Allow unused code until functionality is exposed to the OCaml bindings.
#![allow(dead_code)]

use itertools::Itertools;

use super::{
    merkle::{AccessInfo, MerkleTree},
    tree::{ModifyResult, Tree, TreeIterator},
};
use crate::{state_backend::hash::Hash, storage::DIGEST_SIZE};

/// Assume the proof is for transitioning from state A to state B.
/// The proof needs to be able to:
/// - Contain enough information to be able to run a single step on A
/// - Obtain the hash of the state after the step
pub struct Proof {
    /// State of the final state B
    final_state_hash: Hash,
    /// Partial merkle tree structure of the proof
    partial_tree: MerkleProof,
}

impl Proof {
    /// Create a proof from a partial Merkle tree and the final state hash.
    /// The initial state hash is the root hash of the partial Merkle tree so it is not included separately.
    pub fn new(proof: MerkleProof, final_state_hash: Hash) -> Self {
        Self {
            final_state_hash,
            partial_tree: proof,
        }
    }
}

/// Merkle proof tree structure.
///
/// Leaves can be read and/or written to.
/// If a read was done, the content will be stored in the proof.
/// If a write was done, the written content is not necessary since the semantics of running the step will
/// deduce the written contents.
///
/// A proof will have the shape of a subtree of a [`MerkleTree`].
/// The structure of the full [`MerkleTree`] is known statically (since it represents the whole state of the PVM)
/// so the number of children of a node and the sizes of the leaves
/// do not need to be stored in either the proof or its encoding.
pub type MerkleProof = Tree<MerkleProofLeaf>;

/// Type used to describe the leaves of a [`MerkleProof`].
/// For more details see the documentation of [`MerkleProof`].
#[derive(Clone)]
pub enum MerkleProofLeaf {
    /// A leaf that is not read. It may be written.
    /// Contains the hash of the contents from initial state.
    ///
    /// Note: a blinded leaf can correspond to a blinded subtree in a [`MerkleTree`] (due to compression)
    Blind(Hash),
    /// A leaf that is read. It may also be written.
    /// Contains the read data from the initial state.
    /// The initial hash can be deduced based on the read data.
    Read(Vec<u8>),
}

impl From<MerkleTree> for MerkleProof {
    /// Transform a [`MerkleTree`] to a [`MerkleProof`]
    fn from(tree: MerkleTree) -> Self {
        match tree {
            MerkleTree::Leaf(hash, access_info, vec) => match access_info {
                AccessInfo::NoAccess => Tree::Leaf(MerkleProofLeaf::Blind(hash)),
                AccessInfo::Write => Tree::Leaf(MerkleProofLeaf::Blind(hash)),
                AccessInfo::Read => Tree::Leaf(MerkleProofLeaf::Read(vec)),
                AccessInfo::ReadWrite => Tree::Leaf(MerkleProofLeaf::Read(vec)),
            },
            MerkleTree::Node(_, vec) => {
                Tree::Node(vec.into_iter().map(MerkleProof::from).collect())
            }
        }
    }
}

impl MerkleProof {
    /// Return a 2-bit tag for the variant of the node in the proof.
    pub fn to_raw_tag(&self) -> Tag {
        match self {
            MerkleProof::Node(_) => Tag::Node,
            MerkleProof::Leaf(MerkleProofLeaf::Blind(_)) => Tag::Leaf(LeafTag::Blind),
            MerkleProof::Leaf(MerkleProofLeaf::Read(_)) => Tag::Leaf(LeafTag::Read),
        }
    }
}

#[derive(Clone, Copy, PartialEq)]
pub enum Tag {
    Node,
    Leaf(LeafTag),
}

#[derive(Clone, Copy, PartialEq)]
pub enum LeafTag {
    Blind,
    Read,
}

impl From<&MerkleProof> for Tag {
    fn from(value: &MerkleProof) -> Self {
        match value {
            MerkleProof::Node(_) => Tag::Node,
            MerkleProof::Leaf(MerkleProofLeaf::Blind(_)) => Tag::Leaf(LeafTag::Blind),
            MerkleProof::Leaf(MerkleProofLeaf::Read(_)) => Tag::Leaf(LeafTag::Read),
        }
    }
}

impl TryFrom<u8> for Tag {
    type Error = DeserialiseError;

    fn try_from(value: u8) -> Result<Self, Self::Error> {
        match value {
            0b00 => Ok(Self::Node),
            0b10 => Ok(Self::Leaf(LeafTag::Blind)),
            0b11 => Ok(Self::Leaf(LeafTag::Read)),
            _ => Err(DeserialiseError::InvalidTag),
        }
    }
}

impl From<Tag> for u8 {
    fn from(value: Tag) -> Self {
        match value {
            Tag::Node => 0b00,
            Tag::Leaf(leaf_tag) => match leaf_tag {
                LeafTag::Blind => 0b10,
                LeafTag::Read => 0b11,
            },
        }
    }
}

impl From<LeafTag> for Tag {
    fn from(value: LeafTag) -> Self {
        Tag::Leaf(value)
    }
}

impl Tag {
    fn is_leaf(&self) -> bool {
        self != &Tag::Node
    }
}

fn serialise_raw_tags(raw_tags: impl Iterator<Item = Tag>) -> Vec<u8> {
    // Tag serialisation to bytes depends on the number of bits required to hold a raw tag
    // Here, a raw tag is 2 bits wide, hence we use 8 / 2 = 4 chunks
    raw_tags
        .chunks(4)
        .into_iter()
        .map(|chunk| {
            chunk.zip([6, 4, 2, 0]).fold(0, |acc: u8, (tag, offset)| {
                let bits = u8::from(tag) << offset;
                acc | bits
            })
        })
        .collect()
}

fn iter_raw_tags(proof: &MerkleProof) -> impl Iterator<Item = Tag> + '_ {
    TreeIterator::new(proof)
        .into_iter()
        .map(|subtree| subtree.into())
}

fn serialise_proof_values(proof: &MerkleProof) -> impl Iterator<Item = u8> + '_ {
    TreeIterator::new(proof)
        .into_iter()
        .flat_map(move |subtree| match subtree {
            MerkleProof::Leaf(MerkleProofLeaf::Read(vec)) => vec,
            MerkleProof::Leaf(MerkleProofLeaf::Blind(hash)) => hash.as_ref(),
            MerkleProof::Node(_) => &[],
        })
        .copied()
}

/// Serialise a merkle proof to an array of bytes
/// In the encoding, lengths are not necessary, but tags are,
/// since the tags depend on runtime information and events
pub fn serialise_proof(proof: &Proof) -> impl Iterator<Item = u8> + '_ {
    // Here we collect the `iter_raw_tags` iterator to be able to chunkify it and transform it
    // by compressing the `Tag` tags to a byte-array, fully utilising the bytes capacity.
    let final_hash_encoding = proof.final_state_hash.as_ref().iter().copied();
    let tags_encoding = serialise_raw_tags(iter_raw_tags(&proof.partial_tree)).into_iter();
    let nodes_encoding = serialise_proof_values(&proof.partial_tree);

    final_hash_encoding
        .chain(tags_encoding)
        .chain(nodes_encoding)
}

pub enum DeserialiseError {
    ExpectedLeaf,
    ExpectedNode,
    InvalidTag,
    NotEnoughBytes,
    TooManyBytes,
}

pub type Shape = Tree<usize>;

impl Shape {
    fn total_size(&self) -> usize {
        match self {
            Tree::Node(vec) => vec.iter().map(Shape::total_size).sum(),
            Tree::Leaf(size) => *size,
        }
    }
}

fn deserialise_final_hash_encoding(
    bytes: &mut impl Iterator<Item = u8>,
) -> Result<Hash, DeserialiseError> {
    let mut digest = [0; DIGEST_SIZE];
    for b in digest.iter_mut() {
        match bytes.next() {
            None => return Err(DeserialiseError::NotEnoughBytes),
            Some(byte) => *b = byte,
        }
    }
    Ok(Hash::from(digest))
}

fn deserialise_merkle_proof_tags(
    bytes: &mut impl Iterator<Item = u8>,
    full_shape: Shape,
) -> Result<Tree<(usize, LeafTag)>, DeserialiseError> {
    let mut buffered_raw_tags = vec![];
    let mut get_next_tag = || -> Result<Tag, DeserialiseError> {
        if buffered_raw_tags.is_empty() {
            let byte = bytes.next().ok_or(DeserialiseError::NotEnoughBytes)?;
            buffered_raw_tags = [0, 2, 4, 6].map(|offset| (byte >> offset) | 0b11).to_vec();
        }

        debug_assert!(!buffered_raw_tags.is_empty());

        let raw_tag = buffered_raw_tags.pop().unwrap();
        Tag::try_from(raw_tag)
    };

    full_shape.modify_shape(&mut |subtree| {
        let tag = get_next_tag()?;

        match tag {
            Tag::Leaf(leaf_tag) => match subtree {
                Tree::Node(_) => Ok(ModifyResult::LeafStop((subtree.total_size(), leaf_tag))),
                Tree::Leaf(size) => Ok(ModifyResult::LeafStop((size, leaf_tag))),
            },
            Tag::Node => match subtree {
                Tree::Node(children) => Ok(ModifyResult::NodeContinue(children)),
                Tree::Leaf(_) => Err(DeserialiseError::ExpectedLeaf),
            },
        }
    })
}

fn deserialise_merkle_proof_values(
    bytes: &mut impl Iterator<Item = u8>,
    shape: Tree<(usize, LeafTag)>,
) -> Result<MerkleProof, DeserialiseError> {
    shape.map(&mut |(size, tag)| match tag {
        LeafTag::Blind => {
            let mut digest = [0; DIGEST_SIZE];
            for b in digest.iter_mut() {
                *b = bytes.next().ok_or(DeserialiseError::NotEnoughBytes)?;
            }
            Ok(MerkleProofLeaf::Blind(Hash::from(digest)))
        }
        LeafTag::Read => {
            let mut data = Vec::with_capacity(size);
            for _ in 0..size {
                data.push(bytes.next().ok_or(DeserialiseError::NotEnoughBytes)?);
            }
            Ok(MerkleProofLeaf::Read(data))
        }
    })
}

fn deserialise_merkle_proof(
    bytes: &mut impl Iterator<Item = u8>,
    full_shape: Shape,
) -> Result<MerkleProof, DeserialiseError> {
    let proof_shape = deserialise_merkle_proof_tags(bytes, full_shape)?;
    deserialise_merkle_proof_values(bytes, proof_shape)
}

pub fn deserialise_proof(
    mut bytes: impl Iterator<Item = u8>,
    full_shape: Shape,
) -> Result<Proof, DeserialiseError> {
    let final_hash = deserialise_final_hash_encoding(&mut bytes)?;
    let merkle_proof = deserialise_merkle_proof(&mut bytes, full_shape)?;

    // we expect the iterator to be fully consumed when deserialising a proof
    if bytes.next().is_some() {
        return Err(DeserialiseError::TooManyBytes);
    }

    Ok(Proof::new(merkle_proof, final_hash))
}

#[cfg(test)]
mod tests {
    use proptest::proptest;

    use super::{serialise_proof, MerkleProof, MerkleProofLeaf};
    use crate::{
        state_backend::proof_backend::proof::Proof,
        storage::{Hash, DIGEST_SIZE},
    };

    struct SerialisationBound {
        nodes_count: u64,
        content_size: u64,
    }

    impl SerialisationBound {
        fn node_combine(children: Vec<SerialisationBound>) -> SerialisationBound {
            children
                .into_iter()
                // The base fold value has node count 1 to account for the node combining the children
                .fold(
                    SerialisationBound {
                        nodes_count: 1,
                        content_size: 0,
                    },
                    |a, b| SerialisationBound {
                        nodes_count: a.nodes_count + b.nodes_count,
                        content_size: a.content_size + b.content_size,
                    },
                )
        }

        fn expected_serialisation_length(&self) -> usize {
            let hashes_size = 2 * DIGEST_SIZE as u64;
            let tags_size = self.nodes_count / 4 + (self.nodes_count % 4 != 0) as u64;
            (hashes_size + tags_size + self.content_size) as usize
        }

        fn from_merkle_leaf(leaf: &MerkleProof) -> Self {
            match leaf {
                MerkleProof::Node(_) => panic!("Expected a merkle proof leaf"),
                MerkleProof::Leaf(MerkleProofLeaf::Blind(hash)) => Self {
                    nodes_count: 1,
                    content_size: hash.as_ref().len() as u64,
                },
                MerkleProof::Leaf(MerkleProofLeaf::Read(data)) => Self {
                    nodes_count: 1,
                    content_size: data.len() as u64,
                },
            }
        }
    }

    fn generate_rand_leaf() -> MerkleProof {
        let leaf_type: u8 = rand::random::<u8>() % 2 + 2;
        let length: usize = rand::random::<usize>() % 100 + 1;

        let raw_array: Vec<u8> = (0..length).into_iter().map(|_| rand::random()).collect();
        let blind_hash: Hash = Hash::blake2b_hash_bytes(&raw_array).unwrap();

        match leaf_type {
            0b11 => MerkleProof::Leaf(MerkleProofLeaf::Read(raw_array)),
            0b10 => MerkleProof::Leaf(MerkleProofLeaf::Blind(blind_hash)),
            _ => unreachable!(),
        }
    }

    fn check_serialisation(tree: MerkleProof, tree_correct_bytes: &[u8]) {
        let final_state_hash = Hash::blake2b_hash_bytes(&rand::random::<[u8; 10]>()).unwrap();
        let proof = Proof::new(tree, final_state_hash);

        let ser_bytes: Vec<u8> = serialise_proof(&proof).collect();
        assert_eq!(
            ser_bytes.as_slice(),
            &[final_state_hash.as_ref(), tree_correct_bytes].concat()
        );
    }

    #[test]
    fn serialise_leaf_trees() {
        let raw_array: [u8; 10] = rand::random();

        let rleaf = MerkleProofLeaf::Read(raw_array.to_vec());
        check_serialisation(
            MerkleProof::Leaf(rleaf),
            &[&[0b11 << 6], raw_array.as_slice()].concat(),
        );

        let hash = Hash::blake2b_hash_bytes(&raw_array).unwrap();
        check_serialisation(
            MerkleProof::Leaf(MerkleProofLeaf::Blind(hash)),
            &[&[0b10 << 6], hash.as_ref()].concat(),
        );
    }

    #[test]
    fn serialise_1_level() {
        let h1 = Hash::blake2b_hash_bytes(&[1, 2, 3]).unwrap();
        let h2 = Hash::blake2b_hash_bytes(&[20, 30, 1, 5, 6]).unwrap();

        let n1 = MerkleProof::Leaf(MerkleProofLeaf::Read(vec![12, 15, 30, 40]));
        let n2 = MerkleProof::Leaf(MerkleProofLeaf::Blind(h1));
        let n3 = MerkleProof::Leaf(MerkleProofLeaf::Blind(h2));
        let n4 = MerkleProof::Leaf(MerkleProofLeaf::Read(vec![123, 234, 42, 1, 2, 3]));

        let root = MerkleProof::Node(vec![n1.clone()]);
        check_serialisation(root, &[0b00 << 6 | 0b11 << 4, 12, 15, 30, 40]);

        let root = MerkleProof::Node(vec![n1.clone(), n2.clone()]);
        check_serialisation(
            root,
            &[
                &[0b00 << 6 | 0b10 << 4 | 0b11 << 2],
                h1.as_ref(),
                &[12, 15, 30, 40],
            ]
            .concat(),
        );

        let root = MerkleProof::Node(vec![n1.clone(), n2.clone(), n3.clone()]);
        check_serialisation(
            root,
            &[
                &[0b00 << 6 | 0b10 << 4 | 0b10 << 2 | 0b11],
                h2.as_ref(),
                h1.as_ref(),
                &[12, 15, 30, 40],
            ]
            .concat(),
        );

        let root = MerkleProof::Node(vec![n4.clone(), n3.clone(), n2.clone(), n1.clone()]);
        check_serialisation(
            root,
            &[
                &[0b00 << 6 | 0b11 << 4 | 0b10 << 2 | 0b10, 0b11 << 6],
                [12, 15, 30, 40].as_ref(),
                h1.as_ref(),
                h2.as_ref(),
                &[123, 234, 42, 1, 2, 3],
            ]
            .concat(),
        )
    }

    fn check_bounds(tree: MerkleProof, bound: &SerialisationBound) {
        let final_state_hash = Hash::blake2b_hash_bytes(&rand::random::<[u8; 10]>()).unwrap();
        let proof = Proof::new(tree, final_state_hash);

        let serialisation: Vec<_> = super::serialise_proof(&proof).collect();
        assert!(serialisation.len() <= bound.expected_serialisation_length());
    }

    #[test]
    fn bounds_1_level() {
        for i in 1..20 {
            let children: Vec<_> = (0..i).into_iter().map(|_| generate_rand_leaf()).collect();
            let bounds = children
                .iter()
                .map(|node| SerialisationBound::from_merkle_leaf(node))
                .collect();

            let root = MerkleProof::Node(children);
            let bound = SerialisationBound::node_combine(bounds);

            check_bounds(root, &bound);
        }
    }

    #[test]
    fn bounds_n_levels() {
        proptest!(|(total_length in 100..300)| {
            let mut nodes: Vec<_> = (0..total_length).into_iter().map(|_| {
                let leaf = generate_rand_leaf();
                let bound = SerialisationBound::from_merkle_leaf(&leaf);
                (leaf, bound)
            }).collect();

            while nodes.len() > 1 {
                let mut new_nodes = vec![];
                let mut iter = nodes.into_iter();

                let mut nothing_taken = false;
                while !nothing_taken {
                    // number of children of a node is between 2 and 10.
                    let nr_children = rand::random::<usize>() % 8 + 2;

                    let mut new_children = vec![];
                    let mut new_bounds = vec![];
                    for _ in 0..nr_children {
                        if let Some((child, bound)) = iter.next() {
                            new_children.push(child);
                            new_bounds.push(bound);
                        }
                    }

                    nothing_taken = new_bounds.is_empty();

                    if !nothing_taken {
                        let node = MerkleProof::Node(new_children);
                        let bound = SerialisationBound::node_combine(new_bounds);

                        new_nodes.push((node, bound));
                    }
                }

                nodes = new_nodes;
            }

            let (root, bound) = &nodes[0];
            check_bounds(root.clone(), bound);
        });
    }
}
