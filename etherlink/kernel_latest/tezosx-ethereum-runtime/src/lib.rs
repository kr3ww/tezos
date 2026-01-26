// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use alloy_primitives::{hex::FromHex, Address, Bytes, Keccak256};
use primitive_types::H160;
use revm::context::result::ExecutionResult;
use revm::state::AccountInfo;
use revm_etherlink::{
    helpers::legacy::u256_to_alloy, precompiles::constants::ALWAYS_REVERT_SOL_CONTRACT,
    run_transaction, storage::world_state_handler::StorageAccount, GasData,
};
use tezos_ethereum::block::{BlockConstants, BlockFees};
use tezos_evm_runtime::runtime::Runtime;
use tezosx_interfaces::{AliasCreationContext, RuntimeInterface, TezosXRuntimeError};

/// Default spec ID for EVM execution in alias creation.
const DEFAULT_SPEC_ID: revm::primitives::hardfork::SpecId =
    revm::primitives::hardfork::SpecId::OSAKA;

pub struct EthereumRuntime;

impl RuntimeInterface for EthereumRuntime {
    fn generate_alias<Host: Runtime>(
        &self,
        host: &mut Host,
        native_address: &[u8],
        context: AliasCreationContext,
    ) -> Result<Vec<u8>, TezosXRuntimeError> {
        // Compute the alias address deterministically from the native address
        let mut hasher = Keccak256::new();
        hasher.update(native_address);
        let hash = hasher.finalize();
        let alias = alloy_primitives::Address::from_slice(&hash[0..20]);

        // Convert context to BlockConstants for REVM execution
        // Note: primitive_types::U256 is the same type in both crates
        let block_constants = BlockConstants {
            number: context.block_number,
            coinbase: H160::zero(),
            timestamp: context.timestamp,
            gas_limit: context.gas_limit,
            block_fees: BlockFees::new(
                context.base_fee_per_gas,
                context.base_fee_per_gas,
                primitive_types::U256::zero(),
            ),
            chain_id: primitive_types::U256::from(context.chain_id),
            tezos_experimental_features: true,
            prevrandao: None,
        };

        // Create gas data for the transaction
        // Extract gas price from base_fee_per_gas (as u128)
        let gas_price = context.base_fee_per_gas.low_u128();
        let gas_data = GasData::new(context.gas_limit, gas_price, context.gas_limit);

        // Use zero address as caller (native address is not in Ethereum format)
        let caller = Address::ZERO;

        // Convert value from context to alloy U256
        let value = u256_to_alloy(&context.value);

        // Get the contract bytecode to deploy
        let contract_bytecode =
            Bytes::from_hex(ALWAYS_REVERT_SOL_CONTRACT).map_err(|e| {
                TezosXRuntimeError::Custom(format!(
                    "Failed to parse contract bytecode: {e}"
                ))
            })?;

        // Run the EVM transaction to create the contract
        // destination = None means this is a contract creation
        let outcome = run_transaction(
            host,
            registry,
            DEFAULT_SPEC_ID,
            &block_constants,
            None, // transaction hash
            caller,
            None, // destination (None for contract creation)
            contract_bytecode,
            gas_data,
            value, // value from context to cover deployment costs
            revm::context::transaction::AccessList(vec![]),
            None,  // authorization_list
            None,  // tracer_input
            false, // is_simulation
        )
        .map_err(|e| {
            TezosXRuntimeError::Custom(format!("EVM execution failed: {e:?}"))
        })?;

        // Check that the contract was created successfully
        match outcome.result {
            ExecutionResult::Success { output, .. } => {
                // For contract creation, the output contains the deployed contract address
                if let revm::context::result::Output::Create(_, Some(created_address)) =
                    output
                {
                    // Copy the deployed code to our alias address
                    let created_account = StorageAccount::from_address(&created_address)?;
                    let created_info = created_account.info(host)?;

                    let mut alias_account = StorageAccount::from_address(&alias)?;
                    let mut alias_info = alias_account.info(host)?;
                    alias_info.code_hash = created_info.code_hash;
                    alias_account.set_info(host, alias_info)?;

                    // Clear the temporary created contract (remove code from that address)
                    let mut created_account_mut =
                        StorageAccount::from_address(&created_address)?;
                    created_account_mut.set_info(host, AccountInfo::default())?;
                }
                Ok(alias.0.to_vec())
            }
            ExecutionResult::Revert { output, .. } => Err(TezosXRuntimeError::Custom(
                format!("Contract deployment reverted: {:?}", output),
            )),
            ExecutionResult::Halt { reason, .. } => Err(TezosXRuntimeError::Custom(
                format!("Contract deployment halted: {:?}", reason),
            )),
        }
    }

    fn call<Host: Runtime>(
        &self,
        _registry: &impl tezosx_interfaces::Registry,
        host: &mut Host,
        _from: &[u8],
        to: &[u8],
        amount: primitive_types::U256,
        _data: &[u8],
    ) -> Result<Vec<u8>, TezosXRuntimeError> {
        if to.len() != 20 {
            return Err(TezosXRuntimeError::Custom(
                "Invalid address length".to_string(),
            ));
        }
        let mut addr = [0u8; 20];
        addr.copy_from_slice(to);
        let to = Address::from(addr);
        // TODO: Implement a real EVM call here.
        // For now it only implements a transfer of amount.
        let amount = u256_to_alloy(&amount);
        let mut to_account = StorageAccount::from_address(&to)?;
        let mut to_info = to_account.info(host)?;
        to_info.balance = to_info
            .balance
            .checked_add(amount)
            .ok_or_else(|| TezosXRuntimeError::Custom("Balance overflow".to_string()))?;
        to_account.set_info(host, to_info)?;
        Ok(vec![])
    }

    fn address_from_string(
        &self,
        address_str: &str,
    ) -> Result<Vec<u8>, TezosXRuntimeError> {
        let address = Address::from_hex(address_str).map_err(|e| {
            TezosXRuntimeError::Custom(format!("Invalid address string: {e}"))
        })?;
        Ok(address.0.to_vec())
    }

    #[cfg(feature = "testing")]
    fn get_balance<Host: Runtime>(
        &self,
        _host: &mut Host,
        _address: &[u8],
    ) -> Result<primitive_types::U256, TezosXRuntimeError> {
        unimplemented!("Use mocks if you are in tests")
    }

    #[cfg(feature = "testing")]
    fn string_from_address(&self, _address: &[u8]) -> Result<String, TezosXRuntimeError> {
        unimplemented!("Use mocks if you are in tests")
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use alloy_primitives::B256;
    use tezos_evm_runtime::runtime::MockKernelHost;
    use tezosx_interfaces::Registry;

    const GAS_LIMIT: u64 = 30_000_000;
    const CHAIN_ID: u64 = 42793;

    fn create_test_context() -> AliasCreationContext {
        AliasCreationContext {
            gas_limit: GAS_LIMIT,
            chain_id: CHAIN_ID,
            timestamp: primitive_types::U256::from(1),
            block_number: primitive_types::U256::from(1),
            base_fee_per_gas: primitive_types::U256::zero(),
            value: primitive_types::U256::zero(), // No value needed when base_fee is zero
        }
    }

    #[test]
    fn test_generate_alias_creates_contract_at_deterministic_address() {
        let mut host = MockKernelHost::default();
        let registry: Registry<MockKernelHost> = Registry::new();
        let runtime = EthereumRuntime;

        let native_address = b"tz1abc123";
        let context = create_test_context();

        let alias = runtime
            .generate_alias(&registry, &mut host, native_address, context)
            .expect("generate_alias should succeed");

        // Alias should be 20 bytes (Ethereum address)
        assert_eq!(alias.len(), 20);

        // Same native address should always produce same alias
        let context2 = create_test_context();
        let alias2 = runtime
            .generate_alias(&registry, &mut host, native_address, context2)
            .expect("generate_alias should succeed");
        assert_eq!(alias, alias2);
    }

    #[test]
    fn test_generate_alias_different_addresses_produce_different_aliases() {
        let mut host = MockKernelHost::default();
        let registry: Registry<MockKernelHost> = Registry::new();
        let runtime = EthereumRuntime;

        let alias1 = runtime
            .generate_alias(&registry, &mut host, b"tz1abc", create_test_context())
            .unwrap();
        let alias2 = runtime
            .generate_alias(&registry, &mut host, b"tz1xyz", create_test_context())
            .unwrap();

        assert_ne!(alias1, alias2);
    }

    #[test]
    fn test_generate_alias_deploys_contract_with_code() {
        let mut host = MockKernelHost::default();
        let registry: Registry<MockKernelHost> = Registry::new();
        let runtime = EthereumRuntime;

        let native_address = b"tz1test";
        let context = create_test_context();

        let alias_bytes = runtime
            .generate_alias(&registry, &mut host, native_address, context)
            .expect("generate_alias should succeed");

        // Check that the alias address has contract code (non-default code_hash)
        let alias = Address::from_slice(&alias_bytes);
        let alias_account = StorageAccount::from_address(&alias).unwrap();
        let alias_info = alias_account.info(&mut host).unwrap();

        assert_ne!(
            alias_info.code_hash,
            B256::default(),
            "Alias should have contract code deployed"
        );
    }
}
