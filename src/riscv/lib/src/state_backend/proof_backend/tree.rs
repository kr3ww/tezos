// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Module for tree utils like types, traversals.
//!
//! All the traversals implemented in this module should be the same to maintain consistency,
//! which is required for serialisation / deserialisation

use itertools::Itertools;

/// Wrapper type for tree-like structures to enable traversing them with an iterator.
///
/// The traversal is DFS style (Depth first search)
pub struct TreeIterator<'a, A> {
    root: &'a Tree<A>,
}

impl<'a, A> TreeIterator<'a, A> {
    /// Create a [`TreeIterator`] by specifying the root of the tree.
    pub fn new(root: &'a Tree<A>) -> Self {
        Self { root }
    }
}

impl<'a, A> IntoIterator for TreeIterator<'a, A> {
    type Item = &'a Tree<A>;

    type IntoIter = TreeIteratorImpl<'a, A>;

    fn into_iter(self) -> Self::IntoIter {
        TreeIteratorImpl {
            stack: Vec::from([self.root]),
        }
    }
}

/// Helper struct to facilitate the implementation of the iterator.
///
/// This struct holds the intermediary states between successive [`Iterator::next()`] calls.
pub struct TreeIteratorImpl<'a, A> {
    stack: Vec<&'a Tree<A>>,
}

/// Traverse the given [`self`] tree in a DFS order.
impl<'a, A> Iterator for TreeIteratorImpl<'a, A> {
    type Item = &'a Tree<A>;

    fn next(&mut self) -> Option<Self::Item> {
        // If stack is empty, then we finished iterating through the merkle proof tree
        let node = self.stack.pop()?;
        if let Tree::Node(children) = node {
            self.stack.extend(children);
        }

        Some(node)
    }
}

pub enum Tree<T> {
    Node(Vec<Self>),
    Leaf(T),
}

impl<T: Clone> Clone for Tree<T> {
    fn clone(&self) -> Self {
        match self {
            Tree::Node(vec) => Tree::Node(vec.clone()),
            Tree::Leaf(data) => Tree::Leaf(data.clone()),
        }
    }
}

pub enum ModifyResult<T, L> {
    NodeContinue(Vec<T>),
    LeafStop(L),
}

impl<A> Tree<A> {
    pub fn modify_shape<B, E, M: FnMut(Tree<A>) -> Result<ModifyResult<Tree<A>, B>, E>>(
        self,
        modify: &mut M,
    ) -> Result<Tree<B>, E> {
        match modify(self)? {
            ModifyResult::LeafStop(new_data) => Ok(Tree::Leaf(new_data)),
            ModifyResult::NodeContinue(children) => Ok(Tree::Node(
                children
                    .into_iter()
                    .rev()
                    .map(|c| c.modify_shape(modify))
                    .try_collect()?,
            )),
        }
    }

    /// Note: The traversal order should correspond with the one in [`Tree::modify_shape`] and [`TreeIteratorImpl`]
    pub fn map<B, E, M: FnMut(A) -> Result<B, E>>(self, map: &mut M) -> Result<Tree<B>, E> {
        let tree = match self {
            Tree::Leaf(data) => Tree::Leaf(map(data)?),
            Tree::Node(children) => Tree::Node(
                children
                    .into_iter()
                    .rev()
                    .map(|child| child.map(map))
                    .try_collect()?,
            ),
        };
        Ok(tree)
    }
}
