// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! Custom handler for deploying contracts at a specific address.
//!
//! This module provides a handler that overrides the default CREATE behavior
//! to deploy contracts directly at a pre-calculated address using
//! `CreateScheme::Custom`.

use core::marker::PhantomData;

use revm::{
    context::LocalContextTr,
    context_interface::{Cfg, ContextTr, JournalTr, Transaction},
    handler::{execution, EvmTr, EvmTrError, FrameResult, FrameTr, Handler},
    interpreter::{
        interpreter_action::FrameInit, CreateInputs, CreateScheme, FrameInput,
        SharedMemory,
    },
    primitives::{Address, TxKind},
    state::{Bytecode, EvmState},
};

/// A handler that deploys contracts at a custom address.
///
/// When `deploy_address` is `Some(addr)`, the handler will use
/// `CreateScheme::Custom { address: addr }` instead of the default
/// `CreateScheme::Create`. This allows deploying contracts at
/// pre-calculated addresses.
#[derive(Debug, Clone)]
pub struct CustomDeployHandler<EVM, ERROR, FRAME> {
    /// The address where the contract should be deployed.
    /// If `None`, behaves like the standard mainnet handler.
    pub deploy_address: Option<Address>,
    /// Phantom data for generic type parameters.
    pub _phantom: PhantomData<(EVM, ERROR, FRAME)>,
}

impl<EVM, ERROR, FRAME> CustomDeployHandler<EVM, ERROR, FRAME> {
    /// Creates a new handler that deploys at the specified address.
    pub fn new(deploy_address: Address) -> Self {
        Self {
            deploy_address: Some(deploy_address),
            _phantom: PhantomData,
        }
    }
}

impl<EVM, ERROR, FRAME> Default for CustomDeployHandler<EVM, ERROR, FRAME> {
    fn default() -> Self {
        Self {
            deploy_address: None,
            _phantom: PhantomData,
        }
    }
}

impl<EVM, ERROR, FRAME> Handler for CustomDeployHandler<EVM, ERROR, FRAME>
where
    EVM: EvmTr<
        Context: ContextTr<Journal: JournalTr<State = EvmState>, Local: LocalContextTr>,
        Frame = FRAME,
    >,
    ERROR: EvmTrError<EVM>,
    FRAME: FrameTr<FrameResult = FrameResult, FrameInit = FrameInit>,
{
    type Evm = EVM;
    type Error = ERROR;
    type HaltReason = revm::context_interface::result::HaltReason;

    /// Creates initial frame input using transaction parameters, gas limit and configuration.
    ///
    /// This override uses `CreateScheme::Custom` when `deploy_address` is set,
    /// allowing contracts to be deployed at a specific address.
    #[inline]
    fn first_frame_input(
        &mut self,
        evm: &mut Self::Evm,
        gas_limit: u64,
    ) -> Result<FrameInit, Self::Error> {
        let ctx = evm.ctx_mut();
        let mut memory =
            SharedMemory::new_with_buffer(ctx.local().shared_memory_buffer().clone());
        memory.set_memory_limit(ctx.cfg().memory_limit());

        let (tx, journal) = ctx.tx_journal_mut();
        let bytecode = if let Some(&to) = tx.kind().to() {
            let account = &journal.load_account_with_code(to)?.info;

            if let Some(Bytecode::Eip7702(eip7702_bytecode)) = &account.code {
                let delegated_address = eip7702_bytecode.delegated_address;
                let account = &journal.load_account_with_code(delegated_address)?.info;
                Some((
                    account.code.clone().unwrap_or_default(),
                    account.code_hash(),
                ))
            } else {
                Some((
                    account.code.clone().unwrap_or_default(),
                    account.code_hash(),
                ))
            }
        } else {
            None
        };

        // Create the frame input, using custom address if specified
        let frame_input =
            self.create_init_frame_with_custom_address(tx, bytecode, gas_limit);

        Ok(FrameInit {
            depth: 0,
            memory,
            frame_input,
        })
    }
}

impl<EVM, ERROR, FRAME> CustomDeployHandler<EVM, ERROR, FRAME> {
    /// Creates the initial frame input, using `CreateScheme::Custom` if
    /// `deploy_address` is set.
    fn create_init_frame_with_custom_address<TX: Transaction>(
        &self,
        tx: &TX,
        bytecode: Option<(Bytecode, revm::primitives::B256)>,
        gas_limit: u64,
    ) -> FrameInput {
        let input = tx.input().clone();

        match tx.kind() {
            TxKind::Call(_target_address) => {
                // For calls, use the standard behavior
                execution::create_init_frame(tx, bytecode, gas_limit)
            }
            TxKind::Create => {
                // For creates, use custom address if available
                let scheme = match self.deploy_address {
                    Some(address) => CreateScheme::Custom { address },
                    None => CreateScheme::Create,
                };

                FrameInput::Create(Box::new(CreateInputs::new(
                    tx.caller(),
                    scheme,
                    tx.value(),
                    input,
                    gas_limit,
                )))
            }
        }
    }
}
