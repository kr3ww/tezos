// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use crate::storage::binary;

pub trait Traverse {
    fn traverse<V: Visitor>(&self, visitor: &mut V) -> V::Value
    where
        V::Value: Clone;
}

pub trait Visitor {
    type Value;

    fn leaf(&mut self, data: &[u8]) -> Self::Value;

    fn node(&mut self, data: Vec<Self::Value>) -> Self::Value;
}

pub struct SerialiseVisitor {}

impl SerialiseVisitor {
    pub fn new() -> Self {
        Self {}
    }
}

impl Default for SerialiseVisitor {
    fn default() -> Self {
        Self::new()
    }
}

impl Visitor for SerialiseVisitor {
    type Value = Vec<u8>;

    fn leaf(&mut self, data: &[u8]) -> Self::Value {
        data.to_vec()
    }

    fn node(&mut self, data: Vec<Self::Value>) -> Self::Value {
        binary::serialise(&data).unwrap()
    }
}

impl Traverse for () {
    fn traverse<V: super::traverse::Visitor>(&self, visitor: &mut V) -> V::Value
    where
        V::Value: Clone,
    {
        let data = binary::serialise(&self).unwrap();
        visitor.leaf(data.as_slice())
    }
}
