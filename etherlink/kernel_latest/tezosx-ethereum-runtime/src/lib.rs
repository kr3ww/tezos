// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use alloy_primitives::{hex::FromHex, Address, Bytes, Keccak256};
use revm::context::result::ExecutionResult;
use revm_etherlink::{
    helpers::legacy::u256_to_alloy,
    precompiles::constants::ALWAYS_REVERT_INIT_CODE,
    storage::{version::read_evm_version, world_state_handler::StorageAccount},
    tezosx::{
        read_sequencer_pool_address, run_transaction_at_address, TEZOSX_CALLER_ADDRESS,
    },
    GasData,
};
use tezos_ethereum::block::{BlockConstants, BlockFees};
use tezos_evm_runtime::runtime::Runtime;
use tezosx_interfaces::{
    AliasCreationContext, Registry, RuntimeInterface, TezosXRuntimeError,
};

pub struct EthereumRuntime;

impl RuntimeInterface for EthereumRuntime {
    fn generate_alias<Host: Runtime>(
        &self,
        registry: &impl Registry,
        host: &mut Host,
        native_address: &[u8],
        context: AliasCreationContext,
    ) -> Result<Vec<u8>, TezosXRuntimeError> {
        // Compute the alias address deterministically from the native address
        let mut hasher = Keccak256::new();
        hasher.update(native_address);
        let hash = hasher.finalize();
        let alias = alloy_primitives::Address::from_slice(&hash[0..20]);

        // Read EVM version from storage to get the correct spec ID
        let evm_version = read_evm_version(host);

        // Read coinbase (sequencer pool address) from storage
        let coinbase = read_sequencer_pool_address(host).unwrap_or_default();

        // Convert context to BlockConstants for REVM execution
        // Use zero fees so nothing is paid for this internal transaction
        let block_constants = BlockConstants {
            number: context.block_number,
            coinbase,
            timestamp: context.timestamp,
            gas_limit: context.gas_limit,
            block_fees: BlockFees::new(
                primitive_types::U256::zero(),
                primitive_types::U256::zero(),
                primitive_types::U256::zero(),
            ),
            chain_id: primitive_types::U256::from(context.chain_id),
            tezos_experimental_features: true,
            prevrandao: None,
        };

        // Create gas data for the transaction (zero gas price since fees are zero)
        let gas_data = GasData::new(context.gas_limit, 0, context.gas_limit);

        // Use dedicated TezosX caller address (zero address is reserved for simulation)
        let caller = TEZOSX_CALLER_ADDRESS;

        // Use the Solidity-generated init code for the AlwaysRevert contract
        let contract_bytecode = Bytes::copy_from_slice(ALWAYS_REVERT_INIT_CODE);

        // Run the EVM transaction to create the contract directly at the alias address
        // using a custom handler that overrides CREATE to use CreateScheme::Custom
        let outcome = run_transaction_at_address(
            host,
            registry,
            evm_version.into(),
            &block_constants,
            caller,
            contract_bytecode,
            gas_data,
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

    // Need to implement this only for IDE. Not needed in compilation or tests.
    #[cfg(feature = "testing")]
    fn get_balance<Host: Runtime>(
        &self,
        _host: &mut Host,
        _address: &[u8],
    ) -> Result<primitive_types::U256, TezosXRuntimeError> {
        unimplemented!("Use mocks if you are in tests")
    }

    // Need to implement this only for IDE. Not needed in compilation or tests.
    #[cfg(feature = "testing")]
    fn string_from_address(&self, _address: &[u8]) -> Result<String, TezosXRuntimeError> {
        unimplemented!("Use mocks if you are in tests")
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use revm::state::AccountInfo;
    use revm_etherlink::precompiles::constants::ALWAYS_REVERT_SOL_CONTRACT;
    use revm_etherlink::tezosx::TEZOSX_CALLER_ADDRESS;
    use tezos_evm_runtime::runtime::MockKernelHost;
    use tezosx_interfaces::{Registry as RegistryTrait, RuntimeId, TezosXRuntimeError};

    const GAS_LIMIT: u64 = 30_000_000;
    const CHAIN_ID: u64 = 42793;

    /// Mock Registry for testing that delegates to EthereumRuntime
    struct MockRegistry;

    impl RegistryTrait for MockRegistry {
        fn bridge<Host: Runtime>(
            &self,
            _host: &mut Host,
            _destination_runtime: RuntimeId,
            _destination_address: &[u8],
            _source_address: &[u8],
            _amount: primitive_types::U256,
            _data: &[u8],
        ) -> Result<Vec<u8>, TezosXRuntimeError> {
            unimplemented!("bridge not needed for these tests")
        }

        fn generate_alias<Host: Runtime>(
            &self,
            host: &mut Host,
            native_address: &[u8],
            runtime_id: RuntimeId,
            context: AliasCreationContext,
        ) -> Result<Vec<u8>, TezosXRuntimeError> {
            match runtime_id {
                RuntimeId::Ethereum => {
                    EthereumRuntime.generate_alias(self, host, native_address, context)
                }
                _ => Err(TezosXRuntimeError::RuntimeNotFound(runtime_id)),
            }
        }

        fn address_from_string(
            &self,
            _address_str: &str,
            _runtime_id: RuntimeId,
        ) -> Result<Vec<u8>, TezosXRuntimeError> {
            unimplemented!("address_from_string not needed for these tests")
        }
    }

    fn create_test_context() -> AliasCreationContext {
        AliasCreationContext {
            gas_limit: GAS_LIMIT,
            chain_id: CHAIN_ID,
            timestamp: primitive_types::U256::from(1),
            block_number: primitive_types::U256::from(1),
        }
    }

    /// Set up the TezosX caller account with balance for gas
    fn setup_caller_account(host: &mut MockKernelHost) {
        let caller_info = AccountInfo {
            balance: alloy_primitives::U256::MAX,
            nonce: 0,
            code_hash: Default::default(),
            account_id: None,
            code: None,
        };
        let mut caller_account =
            StorageAccount::from_address(&TEZOSX_CALLER_ADDRESS).unwrap();
        caller_account
            .set_info_without_code(host, caller_info)
            .unwrap();
    }

    /// Test that alias addresses are computed deterministically from native addresses.
    #[test]
    fn test_alias_address_is_deterministic() {
        let native_address = b"tz1abc123";

        // Compute alias address using the same algorithm as generate_alias
        let mut hasher = Keccak256::new();
        hasher.update(native_address);
        let hash = hasher.finalize();
        let alias = &hash[0..20];

        // Verify it's 20 bytes
        assert_eq!(alias.len(), 20);

        // Compute again to verify determinism
        let mut hasher2 = Keccak256::new();
        hasher2.update(native_address);
        let hash2 = hasher2.finalize();
        let alias2 = &hash2[0..20];

        assert_eq!(alias, alias2);
    }

    #[test]
    fn test_different_native_addresses_produce_different_aliases() {
        let compute_alias = |native: &[u8]| {
            let mut hasher = Keccak256::new();
            hasher.update(native);
            let hash = hasher.finalize();
            hash[0..20].to_vec()
        };

        let alias1 = compute_alias(b"tz1abc");
        let alias2 = compute_alias(b"tz1xyz");

        assert_ne!(alias1, alias2);
    }

    /// Test that generate_alias deploys a contract with the correct code.
    ///
    /// This test verifies the full EVM execution path including:
    /// - Contract deployment at the deterministic address
    /// - code_hash matches ALWAYS_REVERT_SOL_CONTRACT.code_hash
    /// - Deployed bytecode matches ALWAYS_REVERT_SOL_CONTRACT.code
    ///
    /// Note: This test requires proper EVM state setup including the caller account.
    #[test]
    fn test_generate_alias_deploys_contract_with_correct_code() {
        use revm_etherlink::storage::code::CodeStorage;

        let mut host = MockKernelHost::default();
        setup_caller_account(&mut host);
        let registry = MockRegistry;
        let runtime = EthereumRuntime;

        let native_address = b"tz1test";
        let context = create_test_context();

        let result =
            runtime.generate_alias(&registry, &mut host, native_address, context);

        // The EVM execution requires additional state that MockKernelHost doesn't provide
        // (e.g., precompile state, chain config). Full integration testing is done
        // in revm-etherlink tests. Here we verify the error is from EVM execution,
        // not from address computation.
        match result {
            Ok(alias_bytes) => {
                // If it succeeds, verify the full contract deployment
                assert_eq!(alias_bytes.len(), 20);

                let alias = Address::from_slice(&alias_bytes);
                let alias_account = StorageAccount::from_address(&alias).unwrap();
                let alias_info = alias_account.info(&mut host).unwrap();

                assert_eq!(
                    alias_info.code_hash, ALWAYS_REVERT_SOL_CONTRACT.code_hash,
                    "Alias should have the correct code_hash"
                );

                // Load code from CodeStorage (code is stored separately from account info)
                let code_storage = CodeStorage::new(&alias_info.code_hash)
                    .expect("Failed to create CodeStorage");
                let deployed_code = code_storage
                    .get_code(&mut host)
                    .expect("Failed to get code")
                    .expect("Code should exist");

                assert!(!deployed_code.is_empty(), "Alias code should not be empty");

                assert_eq!(
                    deployed_code.original_byte_slice(),
                    ALWAYS_REVERT_SOL_CONTRACT.code,
                    "Deployed code should match ALWAYS_REVERT_SOL_CONTRACT.code"
                );
            }
            Err(TezosXRuntimeError::Custom(msg)) => {
                panic!("EVM execution failed during alias generation: {msg}")
            }
            Err(e) => panic!("Unexpected error type: {e:?}"),
        }
    }
}
