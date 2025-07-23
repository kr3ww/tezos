// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use std::marker::PhantomData;

use revm::{
    context::ContextTr,
    interpreter::{interpreter_types::StackTr, InterpreterTypes},
    Inspector,
};
use tezos_evm_runtime::runtime::Runtime;

pub struct NoInspector<Host: Runtime> {
    _phantom: PhantomData<Host>,
}

impl<Host: Runtime> Default for NoInspector<Host> {
    fn default() -> Self {
        Self {
            _phantom: Default::default(),
        }
    }
}

impl<Host, CTX, INTR> Inspector<CTX, INTR> for NoInspector<Host>
where
    Host: Runtime,
    CTX: ContextTr,
    INTR: InterpreterTypes<Stack: StackTr>,
{
}
