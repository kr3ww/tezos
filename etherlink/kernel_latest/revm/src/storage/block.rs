// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use revm::primitives::B256;
use tezos_smart_rollup_keyspace::{Key, KeySpace};

use crate::error::EvmDbError;

// Ref. https://www.evm.codes/?fork=cancun#40
// (opcode 0x40: BLOCKHASH)
pub const BLOCKS_STORED: u64 = 256;

/// The index of block hashes by block number, in the EVM world-state
/// keyspace. The block storage maintains it, the `BLOCKHASH` opcode reads it.
const BLOCK_INDEXES_KEY: Key = Key::from_static(b"/blocks/indexes");

fn block_hash_key(block_number: u64) -> Result<Key, EvmDbError> {
    Ok(BLOCK_INDEXES_KEY.concat(format!("/{block_number}"))?)
}

/// Returns the hash of block `block_number` from the index the EVM
/// world-state keyspace holds.
///
/// Errors with [`EvmDbError::MissingBlockHash`] when the block is not
/// indexed, with [`EvmDbError::MalformedBlockHash`] when its entry is not 32
/// bytes long, and with [`EvmDbError::Key`] when `block_number` yields no
/// valid key.
pub fn get_block_hash(
    evm_world_state: &impl KeySpace,
    block_number: u64,
) -> Result<B256, EvmDbError> {
    let block_hash = evm_world_state
        .get(&block_hash_key(block_number)?)
        .ok_or(EvmDbError::MissingBlockHash { block_number })?;

    if block_hash.len() == 32 {
        Ok(B256::from_slice(&block_hash))
    } else {
        Err(EvmDbError::MalformedBlockHash {
            block_number,
            actual_length: block_hash.len(),
        })
    }
}

#[cfg(test)]
mod test {
    use super::get_block_hash;
    use crate::error::EvmDbError;
    use revm::primitives::B256;
    use tezos_evm_runtime::runtime_keyspaces::MockRuntimeKeyspaces;
    use tezos_smart_rollup_host::path::RefPath;
    use tezos_smart_rollup_host::storage::StorageV1;

    // The index is written raw at the durable path the block storage always
    // used, so these also pin the key to that path.
    const BLOCK_1_HASH_PATH: RefPath =
        RefPath::assert_from(b"/evm/world_state/blocks/indexes/1");

    #[test]
    fn test_malformed_hash() {
        let mut rk = MockRuntimeKeyspaces::default();

        let block_number = 1u64;
        rk.host_mut()
            .store_write(&BLOCK_1_HASH_PATH, &[1; 31], 0)
            .unwrap();

        match get_block_hash(rk.evm_world_state(), block_number) {
            Err(EvmDbError::MalformedBlockHash { .. }) => (),
            other => panic!("Expected MalformedBlockHash, got {other:?}"),
        }
    }

    #[test]
    fn test_missing_hash() {
        let rk = MockRuntimeKeyspaces::default();

        match get_block_hash(rk.evm_world_state(), 1) {
            Err(EvmDbError::MissingBlockHash { block_number: 1 }) => (),
            other => panic!("Expected MissingBlockHash, got {other:?}"),
        }
    }

    #[test]
    fn test_valid_hash() {
        let mut rk = MockRuntimeKeyspaces::default();

        let block_number = 1u64;
        let block_hash = &[42; 32];
        rk.host_mut()
            .store_write(&BLOCK_1_HASH_PATH, block_hash, 0)
            .unwrap();

        assert_eq!(
            get_block_hash(rk.evm_world_state(), block_number).unwrap(),
            B256::from(block_hash)
        )
    }
}
