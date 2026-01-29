// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use alloy_primitives::{hex::FromHex, Address, Bytes, Keccak256};
use alloy_sol_types::{sol_data, SolType};
use primitive_types::H160;
use revm::context::result::ExecutionResult;
use revm_etherlink::{
    helpers::legacy::u256_to_alloy,
    precompiles::constants::ALIAS_FORWARDER_CREATION_CONTRACT,
    run_transaction_at_address, storage::world_state_handler::StorageAccount, GasData,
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
        let gas_price = context.base_fee_per_gas.low_u128();
        let gas_data = GasData::new(context.gas_limit, gas_price, context.gas_limit);

        // Use zero address as caller (native address is not in Ethereum format)
        let caller = Address::ZERO;

        // Convert value from context to alloy U256
        let value = u256_to_alloy(&context.value);

        // Get the contract bytecode to deploy
        let contract_bytecode = Bytes::from_hex(ALWAYS_REVERT_SOL_CONTRACT.code)
            .map_err(|e| {
                TezosXRuntimeError::Custom(format!(
                    "Failed to parse contract bytecode: {e}"
                ))
            })?;

        // ABI-encode the native address as constructor argument (string type)
        let native_address_str =
            String::from_utf8(native_address.to_vec()).map_err(|e| {
                TezosXRuntimeError::Custom(format!(
                    "Failed to convert native address to string: {e}"
                ))
            })?;
        let encoded_arg = sol_data::String::abi_encode(&native_address_str);

        // Concatenate bytecode + constructor arguments
        let mut deploy_data = contract_bytecode.to_vec();
        deploy_data.extend_from_slice(&encoded_arg);
        let contract_bytecode = Bytes::from(deploy_data);

        // Run the EVM transaction to create the contract directly at the alias address
        // using a custom handler that overrides CREATE to use CreateScheme::Custom
        let outcome = run_transaction_at_address(
            host,
            registry,
            DEFAULT_SPEC_ID,
            &block_constants,
            caller,
            contract_bytecode,
            gas_data,
            value,
            alias, // deploy directly at this address
        )
        .map_err(|e| {
            TezosXRuntimeError::Custom(format!("EVM execution failed: {e:?}"))
        })?;

        // Check that the contract was created successfully
        match outcome.result {
            ExecutionResult::Success { output, .. } => {
                // Verify the contract was created at the expected alias address
                if let revm::context::result::Output::Create(_, Some(created_address)) =
                    output
                {
                    if created_address != alias {
                        return Err(TezosXRuntimeError::Custom(format!(
                            "Contract created at wrong address: expected {alias:?}, got {created_address:?}"
                        )));
                    }
                }
                Ok(alias.0.to_vec())
            }
            ExecutionResult::Revert { output, .. } => Err(TezosXRuntimeError::Custom(
                format!("Contract deployment reverted: {output:?}"),
            )),
            ExecutionResult::Halt { reason, .. } => Err(TezosXRuntimeError::Custom(
                format!("Contract deployment halted: {reason:?}"),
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
    use tezosx_interfaces::{Registry, RuntimeId, TezosXRuntimeError};

    const GAS_LIMIT: u64 = 30_000_000;
    const CHAIN_ID: u64 = 42793;

    /// Mock Registry for testing that does nothing but satisfies the trait bounds.
    struct MockRegistry;

    impl Registry for MockRegistry {
        fn bridge<Host: tezos_evm_runtime::runtime::Runtime>(
            &self,
            _host: &mut Host,
            _destination_runtime: RuntimeId,
            _destination_address: &[u8],
            _source_address: &[u8],
            _amount: primitive_types::U256,
            _data: &[u8],
        ) -> Result<Vec<u8>, TezosXRuntimeError> {
            Ok(vec![])
        }

        fn generate_alias<Host: tezos_evm_runtime::runtime::Runtime>(
            &self,
            _host: &mut Host,
            _native_address: &[u8],
            _runtime_id: RuntimeId,
            _context: AliasCreationContext,
        ) -> Result<Vec<u8>, TezosXRuntimeError> {
            Ok(vec![])
        }

        fn address_from_string(
            &self,
            _address_str: &str,
            _runtime_id: RuntimeId,
        ) -> Result<Vec<u8>, TezosXRuntimeError> {
            Ok(vec![])
        }
    }

    fn create_test_context() -> AliasCreationContext {
        AliasCreationContext {
            gas_limit: GAS_LIMIT,
            chain_id: CHAIN_ID,
            timestamp: primitive_types::U256::from(1),
            block_number: primitive_types::U256::from(1),
            base_fee_per_gas: primitive_types::U256::zero(),
            value: primitive_types::U256::zero(),
        }
    }

    #[test]
    fn test_generate_alias_creates_contract_at_deterministic_address() {
        let mut host = MockKernelHost::default();
        let registry = MockRegistry;
        let runtime = EthereumRuntime;

        let native_address = b"tz1abc123";
        let context = create_test_context();

        let alias = runtime
            .generate_alias(&registry, &mut host, native_address, context)
            .expect("generate_alias should succeed");

        // Alias should be 20 bytes (Ethereum address)
        assert_eq!(alias.len(), 20);

        // Verify the alias is deterministic by computing it independently
        let mut hasher = Keccak256::new();
        hasher.update(native_address);
        let hash = hasher.finalize();
        let expected_alias = &hash[0..20];
        assert_eq!(alias, expected_alias);
    }

    #[test]
    fn test_generate_alias_different_addresses_produce_different_aliases() {
        let mut host = MockKernelHost::default();
        let registry = MockRegistry;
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
        let registry = MockRegistry;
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

    #[test]
    fn test_generate_alias_stores_native_address_in_storage() {
        let mut host = MockKernelHost::default();
        let registry = MockRegistry;
        let runtime = EthereumRuntime;

        let native_address = b"tz1VSUr8wwNhLAzempoch5d6hLRiTh8Cjcjb";
        let context = create_test_context();

        let alias_bytes = runtime
            .generate_alias(&registry, &mut host, native_address, context)
            .expect("generate_alias should succeed");

        // Check that storage slot 0 is set (contains the native address)
        let alias = Address::from_slice(&alias_bytes);
        let alias_account = StorageAccount::from_address(&alias).unwrap();
        let slot_0 = alias_account
            .get_storage(&mut host, &revm::primitives::U256::ZERO)
            .unwrap();

        // Storage slot 0 should not be zero (it contains the string length or data)
        assert!(
            !slot_0.is_zero(),
            "Storage slot 0 should contain native address data"
        );
    }

    #[test]
    fn test_alias_forwarder_creation_bytecode_substantial() {
        // This test verifies that the AliasForwarder contract creation bytecode
        // is substantial, indicating it includes constructor logic.
        //
        // The constructor now includes logic to forward any pre-existing balance
        // at the deployment address via the RuntimeGateway. This ensures that
        // assets sent to a derived address before the alias was created can be
        // recovered.
        //
        // The actual forwarding of pre-existing balance requires integration
        // testing with a full RuntimeGateway precompile setup, as the precompile
        // needs proper bridge infrastructure to handle the transfer.
        use revm_etherlink::precompiles::constants::ALIAS_FORWARDER_CREATION_CONTRACT;

        // The creation bytecode should be substantial (includes constructor)
        // Before the fix: ~2426 bytes, After the fix: ~3119 bytes
        // The increase is due to the _forwardBalance call in constructor
        assert!(
            ALIAS_FORWARDER_CREATION_CONTRACT.len() > 2500,
            "Creation bytecode should be substantial and include constructor forwarding logic"
        );
    }
}
