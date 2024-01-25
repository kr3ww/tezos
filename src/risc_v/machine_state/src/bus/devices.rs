// SPDX-FileCopyrightText: 2023 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use super::{Address, Addressable};
use crate::backend;
use std::marker::PhantomData;

pub struct InboxDevice<M: backend::Manager> {
    _pd: PhantomData<M>,
}

impl<M: backend::Manager> Addressable<u64> for InboxDevice<M> {
    fn read(&self, addr: Address) -> u64 {
        todo!()
    }

    fn write(&mut self, addr: Address, value: u64) {
        todo!()
    }
}

pub struct OutboxDevice<M: backend::Manager> {
    _pd: PhantomData<M>,
}

pub struct Devices<M: backend::Manager> {
    inbox: InboxDevice<M>,
    outbox: OutboxDevice<M>,
}
