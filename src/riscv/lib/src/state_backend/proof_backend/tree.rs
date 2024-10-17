// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

/// Trait needed for tree-like objects to be traversed in a DFS manner.
pub trait TreeTraversable
where
    Self: Sized,
{
    fn child_nodes(&self) -> &[Self];
}

/// Wrapper type for tree-like structures to enable traversing them with an iterator.
///
/// The traversal is DFS style (Depth first search)
pub struct TreeIterator<'a, Node>
where
    Node: TreeTraversable,
{
    root: &'a Node,
}

impl<'a, Node> TreeIterator<'a, Node>
where
    Node: TreeTraversable,
{
    /// Create a [`TreeIterator`] by specifying the root of the tree.
    pub fn new(root: &'a Node) -> Self {
        Self { root }
    }
}

impl<'a, Node> IntoIterator for TreeIterator<'a, Node>
where
    Node: TreeTraversable,
{
    type Item = &'a Node;

    type IntoIter = TreeIteratorImpl<'a, Node>;

    fn into_iter(self) -> Self::IntoIter {
        TreeIteratorImpl {
            queue: Vec::from([self.root]),
        }
    }
}

/// Helper struct to facilitate the implementation of the iterator.
///
/// This struct holds the intermediary states between successive [`Iterator::next()`] calls.
pub struct TreeIteratorImpl<'a, Node>
where
    Node: TreeTraversable,
{
    queue: Vec<&'a Node>,
}

/// Traverse the given [`self`] tree in a DFS order.
impl<'a, Node> Iterator for TreeIteratorImpl<'a, Node>
where
    Node: TreeTraversable,
{
    type Item = &'a Node;

    fn next(&mut self) -> Option<Self::Item> {
        // If deque is empty, then we finished iterating through the merkle proof tree
        let node = self.queue.pop()?;
        // Add the children nodes to the deque
        Node::child_nodes(node)
            .iter()
            .for_each(|son| self.queue.push(son));

        Some(node)
    }
}
