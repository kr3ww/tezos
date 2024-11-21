// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Module for tree utils like types, traversals.
//!
//! All the traversals implemented in this module should be the same to maintain consistency,
//! which is required for serialisation / deserialisation

/// Trait which should be implemented on types representing trees.
///
/// This primitive is used for implementing the generic pre-order DFS
/// traversal [`impl_modify_map_collect`]
pub trait TreeLeafMaker<D> {
    /// Create a leaf variant from the given `data`.
    fn from_leaf_data(data: D) -> Self;
}

/// Generic tree structure used to model the [`super::proof::MerkleProof`],
/// as well as the full & partial shapes of a [`super::merkle::MerkleTree`].
#[derive(Clone, Debug, PartialEq)]
pub enum Tree<A> {
    Node(Vec<Self>),
    Leaf(A),
}

impl<A> TreeLeafMaker<A> for Tree<A> {
    fn from_leaf_data(data: A) -> Self {
        Tree::Leaf(data)
    }
}

impl<A> Tree<A> {
    /// Iterates over all subtrees in a [`Tree`] in a pre-order DFS traversal.
    pub fn subtree_iterator(&self) -> impl Iterator<Item = &Tree<A>> {
        let mut stack = vec![self];

        std::iter::from_fn(move || {
            let subtree = stack.pop()?;

            if let Tree::Node(children) = subtree {
                stack.extend(children.iter().rev());
            }

            Some(subtree)
        })
    }

    /// Modify the shape of a given [`Tree`].
    ///
    /// Provide a `modify` function which is called for every subtree in a pre-order DFS traversal.
    /// The function returns a [`ModifyResult::LeafStop`] if the subtree will become a leaf
    /// or a [`ModifyResult::NodeContinue`] if the subtree will become a non-leaf node
    /// and will be further traversed by this algorithm.
    pub fn modify_shape<B, E, F: FnMut(Tree<A>) -> Result<ModifyResult<(), Tree<A>, B>, E>>(
        self,
        modify: &mut F,
    ) -> Result<Tree<B>, E> {
        // map & collect are "default"
        impl_modify_map_collect(self, modify, &mut |data| Ok(data), &mut |(), children| {
            Ok(Tree::Node(children))
        })
    }

    /// Perform a shape-preserving map operation over a [`Tree`].
    ///
    /// Note: The traversal order should correspond with the one in [`Tree::modify_shape`] and [`tree_iterator`]
    pub fn map<B, E, F: FnMut(A) -> Result<B, E>>(self, map: &mut F) -> Result<Tree<B>, E> {
        // modify & collect are "default"
        impl_modify_map_collect(
            self,
            &mut |subtree| match subtree {
                Tree::Node(vec) => Ok(ModifyResult::NodeContinue((), vec)),
                Tree::Leaf(data) => Ok(ModifyResult::LeafStop(data)),
            },
            map,
            &mut |(), children| Ok(Tree::Node(children)),
        )
    }
}

/// Intermediary either-like type for implementing [`impl_modify_map_collect`]
#[derive(Clone)]
pub enum ModifyResult<D, N, L> {
    /// Current subtree should be replaced with a node containing the given children,
    /// and an auxiliary data for extra context if needed.
    /// Traversal should continue recursively.
    NodeContinue(D, Vec<N>),
    /// Current subtree is replaced by a leaf containing the given data.
    LeafStop(L),
}

/// Perform generic modify_map_collect
///
/// This is done in 3 steps while traversing the tree in a pre-order DFS traversal:
/// 1. Apply `modify` on current subtree: This operation changes the structure of the current
///    subtree before traversing it's children.
/// 2. When encountering leaves, `map` is called to transform a leaf from `A` to `B` type.
///    This is done on children of subtrees which have been traversed after `modify` was called.
/// 3. After modifying & mapping the children of a node, the `collect` method gathers the newly
///    modified & mapped subtrees to create the new subtree.
pub fn impl_modify_map_collect<
    // A, B, C are types of the leaf content
    A, // A -> B when applying modify
    B, // B -> C when applying map
    C, // [C] -> C when applying collect
    D, // Type of auxiliary data held for a subtree
    E, // Error type when applying `modify` / `map` / `collect`
    // Note: Below trait bound is not needed, but it helps the type checker figure out type A,
    // which avoids having to provide 10 generic type arguments when calling this function
    TA: TreeLeafMaker<A>, // Type of input tree.
    TC: TreeLeafMaker<C>, // Type of result tree
    MOD: FnMut(TA) -> Result<ModifyResult<D, TA, B>, E>,
    MAP: FnMut(B) -> Result<C, E>,
    COL: FnMut(D, Vec<TC>) -> Result<TC, E>,
>(
    root: TA,
    modify: &mut MOD,
    map: &mut MAP,
    collect: &mut COL,
) -> Result<TC, E> {
    enum ProcessEvents<PE, DD> {
        Node(PE),
        Collect(DD, usize),
    }

    let mut process = vec![ProcessEvents::Node(root)];
    let mut done: Vec<TC> = vec![];

    while let Some(event) = process.pop() {
        match event {
            ProcessEvents::Node(subtree) => match modify(subtree)? {
                ModifyResult::LeafStop(data) => {
                    // Instead of pushing a single leaf process on the Process-queue,
                    // map the data and append it directly to the Done-queue
                    done.push(TreeLeafMaker::from_leaf_data(map(data)?));
                }
                ModifyResult::NodeContinue(node_data, children) => {
                    // the only case where we push further process events in the process queue
                    // We have to first push a collect event to know how many children should be collected when forming back the current subtree
                    process.push(ProcessEvents::Collect(node_data, children.len()));

                    process.extend(
                        children
                            .into_iter()
                            .rev()
                            .map(|child| ProcessEvents::Node(child)),
                    );
                }
            },
            ProcessEvents::Collect(node_data, count) => {
                // We need to reconstruct a subtree which is made of `count` children
                // No panic: We are guaranted count < done.len() since every Collect(size)
                // corresponds to size nodes pushed to Done-queue
                let children = done.split_off(done.len() - count);
                done.push(collect(node_data, children)?);
            }
        }
    }

    // No Panic: We only add a single node as root at the beginning of the algorithm
    // which corresponds to this last node in the Done-queue
    let new_root = done.pop().unwrap();

    debug_assert!(done.is_empty());

    Ok(new_root)
}
