// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use crate::database::{EtherlinkVMDB, StorageKeyAdress};
use revm::{
    context::{ContextTr, JournalTr},
    interpreter::{
        interpreter::ReturnDataImpl,
        interpreter_types::{Jumps, StackTr},
        CallInputs, CallOutcome, CreateInputs, CreateOutcome, InstructionResult,
        Interpreter, InterpreterTypes,
    },
    primitives::{Address, U256},
    state::AccountInfo,
    Database, Inspector,
};
use tezos_evm_runtime::runtime::Runtime;

use super::StructStack;

#[derive(Default)]
pub struct Caching {
    execution_address: Address,
}

impl Caching {
    pub fn new() -> Self {
        Caching {
            execution_address: Address::ZERO,
        }
    }

    pub fn end_transaction_layer<
        'a,
        Host: Runtime + 'a,
        CTX: ContextTr<Db = EtherlinkVMDB<'a, Host>>,
    >(
        &self,
        context: &mut CTX,
        instruction_result: InstructionResult,
    ) {
        let layer = context.journal_mut().depth();

        match instruction_result {
            InstructionResult::Stop
            | InstructionResult::Return
            | InstructionResult::SelfDestruct => {
                context.db_mut().commit_storage_cache(layer)
            }
            _ => context.db_mut().revert_layer(&layer),
        };
    }
}

impl<'a, Host, CTX, INTR> Inspector<CTX, INTR> for Caching
where
    Host: Runtime + 'a,
    CTX: ContextTr<Db = EtherlinkVMDB<'a, Host>>,
    INTR: InterpreterTypes<Stack: StackTr + StructStack, ReturnData = ReturnDataImpl>,
{
    fn call(&mut self, _: &mut CTX, inputs: &mut CallInputs) -> Option<CallOutcome> {
        self.execution_address = inputs.bytecode_address;
        // NB: Always return [None] or else the result of the call will be overriden.
        None
    }

    fn step(&mut self, interp: &mut Interpreter<INTR>, context: &mut CTX) {
        let layer = context.journal_mut().depth();
        println!("LAYER {layer}");
        let opcode = interp.bytecode.opcode();
        let is_sstore = opcode == 0x55;

        if is_sstore {
            let address = self.execution_address;
            let mut stack = interp.stack.to_structured_stack();
            let key = U256::from_be_bytes(stack.pop().unwrap_or_default().into());
            let value = U256::from_be_bytes(stack.pop().unwrap_or_default().into());
            let storage_key_address = StorageKeyAdress { address, key };
            context.db_mut().update_storage_cache(
                storage_key_address,
                value,
                Some(layer),
            );
        }
    }

    fn call_end(&mut self, context: &mut CTX, _: &CallInputs, outcome: &mut CallOutcome) {
        self.end_transaction_layer(context, outcome.result.result);
    }

    fn create(
        &mut self,
        context: &mut CTX,
        inputs: &mut CreateInputs,
    ) -> Option<CreateOutcome> {
        if let Ok(Some(AccountInfo { nonce, .. })) = context.db_mut().basic(inputs.caller)
        {
            self.execution_address = inputs.created_address(nonce);
        }
        // NB: Always return [None] or else the result of the create will be overriden.
        None
    }

    fn create_end(
        &mut self,
        context: &mut CTX,
        _: &CreateInputs,
        outcome: &mut CreateOutcome,
    ) {
        self.end_transaction_layer(context, outcome.result.result);
    }
}
