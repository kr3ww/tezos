// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! The block storage of a runtime, under its world-state keyspace.
//!
//! Both runtimes keep their current block under `/blocks/current` and the
//! hashes of their last [`BLOCKS_STORED`] blocks under `/blocks/indexes`. The
//! current block's receipts and transaction objects sit beside it under
//! `/blocks/current`, each as one RLP list; only the EVM runtime writes them.
//! The Michelson runtime alone keeps its recent hashes as a set under
//! `/live_blocks`, for branch validation. The keyspace an accessor receives
//! names the runtime: `/evm/world_state` or `/tez/world_state`.

use primitive_types::{H256, U256};
use revm_etherlink::storage::block::BLOCKS_STORED;
use tezos_ethereum::{
    block::EthBlock,
    keyspace::KeySpaceExtU256,
    transaction::{TransactionObject, TransactionReceipt},
};
use tezos_evm_logging::{log, Level::Info};
use tezos_smart_rollup_keyspace::KeySpace;

use crate::l2block::L2Block;
use rlp::Encodable;

mod key {
    use primitive_types::H256;
    use tezos_smart_rollup_keyspace::{Key, KeyError};

    pub const CURRENT_BLOCK: Key = Key::from_static(b"/blocks/current/block");
    pub const CURRENT_BLOCK_TRANSACTIONS_OBJECTS: Key =
        Key::from_static(b"/blocks/current/transactions_objects");
    pub const CURRENT_BLOCK_TRANSACTIONS_RECEIPTS: Key =
        Key::from_static(b"/blocks/current/transactions_receipts");
    pub const CURRENT_BLOCK_NUMBER: Key = Key::from_static(b"/blocks/current/number");
    pub const CURRENT_BLOCK_HASH: Key = Key::from_static(b"/blocks/current/hash");
    const INDEXES: Key = Key::from_static(b"/blocks/indexes");
    // Recent block hashes (last `BLOCKS_STORED`), indexed by hash; Michelson runtime only.
    const LIVE_BLOCKS: Key = Key::from_static(b"/live_blocks");

    /// Key of the hash of block `number`.
    pub fn block_index(number: u64) -> Result<Key, KeyError> {
        INDEXES.concat(format!("/{number}"))
    }

    /// Key of `hash` in the live-block set.
    pub fn live_block(hash: &H256) -> Result<Key, KeyError> {
        LIVE_BLOCKS.concat(format!("/{}", hex::encode(hash.as_bytes())))
    }
}

fn runtime_of_block(block: &L2Block) -> &'static str {
    match block {
        L2Block::Etherlink(_) => "EVM",
        L2Block::Tezlink(_) => "Michelson",
    }
}

/// Stores `block` as the current block and indexes its hash by its number.
///
/// `world_state` must be the world state of `block`'s own runtime: nothing in
/// the types ties the two together. `maintain_live_blocks` is set for the
/// Michelson runtime alone, which validates operation branches against the
/// set [`is_recent_block_hash`] reads; left unset, the set is neither grown
/// nor evicted from.
///
/// Errors when a key cannot be built or a write to `world_state` fails.
pub fn store_current(
    world_state: &mut impl KeySpace,
    block: &L2Block,
    maintain_live_blocks: bool,
) -> Result<(), crate::Error> {
    store_current_number(world_state, block.number())?;
    world_state.set(&key::CURRENT_BLOCK_HASH, block.hash().as_bytes())?;
    update_block_indexes(world_state, block, maintain_live_blocks)?;
    world_state.set(&key::CURRENT_BLOCK, block.to_bytes())?;
    log!(
        Info,
        "Storing {} block {} at {} containing {} transaction(s) for {} gas used.",
        runtime_of_block(block),
        block.number(),
        block.timestamp(),
        block.number_of_transactions(),
        &block.gas_used_report()
    );
    Ok(())
}

/// Indexes the hash of `block` by its number and drops the index of the
/// block leaving the [`BLOCKS_STORED`] window. With `maintain_live_blocks`,
/// the live-block set follows: the new hash enters it, the evicted one
/// leaves it. Errors when a key cannot be built or a write fails.
pub(crate) fn update_block_indexes(
    world_state: &mut impl KeySpace,
    block: &L2Block,
    maintain_live_blocks: bool,
) -> Result<(), crate::Error> {
    let block_number = block.number().as_u64();
    if let Some(old_block_number) = block_number.checked_sub(BLOCKS_STORED) {
        let old_index = key::block_index(old_block_number)?;
        if maintain_live_blocks {
            // Evict the live-block entry of the block leaving the window; its
            // hash is the value of the number index deleted just below.
            if let Some(old_hash) = world_state.get_prefix_exact::<32>(&old_index) {
                world_state.delete(&key::live_block(&H256(old_hash))?);
            }
        }
        world_state.delete(&old_index);
    }
    world_state.set(&key::block_index(block_number)?, block.hash().as_bytes())?;
    if maintain_live_blocks {
        // Membership is tested with `contains`, so an empty marker suffices;
        // the value is never read.
        world_state.set(&key::live_block(&block.hash())?, b"")?;
    }
    Ok(())
}

/// Returns `true` when `hash` is in `world_state`'s live-block set: one of
/// its last [`BLOCKS_STORED`] blocks, stored with `maintain_live_blocks` set.
/// Always `false` on a world state stored without it. Errors only when the
/// key cannot be built.
pub fn is_recent_block_hash(
    world_state: &impl KeySpace,
    hash: &H256,
) -> Result<bool, crate::Error> {
    Ok(world_state.contains(&key::live_block(hash)?))
}

/// Stores `number` as the number of the current block, little-endian, where
/// [`read_current_number`] reads it. Errors when the write fails.
pub(crate) fn store_current_number(
    world_state: &mut impl KeySpace,
    number: U256,
) -> Result<(), crate::Error> {
    world_state.store_u256_le(&key::CURRENT_BLOCK_NUMBER, number)?;
    Ok(())
}

/// Replaces the transaction objects of the current block with
/// `transactions_objects`, as one RLP list; only the EVM runtime keeps them.
/// Errors when the write fails.
pub fn store_current_transactions_objects(
    world_state: &mut impl KeySpace,
    transactions_objects: &[TransactionObject],
) -> Result<(), crate::Error> {
    let stream = rlp::RlpStream::new_list(transactions_objects.len());
    let bytes = transactions_objects
        .iter()
        .fold(stream, |mut acc, tx_obj| {
            tx_obj.rlp_append(&mut acc);
            acc
        })
        .out()
        .to_vec();
    world_state.set(&key::CURRENT_BLOCK_TRANSACTIONS_OBJECTS, bytes)?;
    Ok(())
}

/// Replaces the receipts of the current block with `receipts`, as one RLP
/// list; only the EVM runtime keeps them. Errors when the write fails.
pub fn store_current_transactions_receipts(
    world_state: &mut impl KeySpace,
    receipts: &[TransactionReceipt],
) -> Result<(), crate::Error> {
    let stream = rlp::RlpStream::new_list(receipts.len());
    let bytes = receipts
        .iter()
        .fold(stream, |mut acc, receipt| {
            receipt.rlp_append(&mut acc);
            acc
        })
        .out()
        .to_vec();
    world_state.set(&key::CURRENT_BLOCK_TRANSACTIONS_RECEIPTS, bytes)?;
    Ok(())
}

/// Returns the current EVM block. Errors when no block was stored yet, or
/// when the stored bytes do not decode as one.
pub fn read_current_etherlink_block(
    evm_world_state: &impl KeySpace,
) -> anyhow::Result<EthBlock> {
    let bytes = evm_world_state.get(&key::CURRENT_BLOCK).ok_or_else(|| {
        anyhow::anyhow!("no current block under {}", evm_world_state.name())
    })?;
    let block_from_bytes = EthBlock::from_bytes(&bytes)?;
    Ok(block_from_bytes)
}

/// Returns the number of the current block. `None` when the key holds
/// nothing, or fewer than 32 bytes.
pub fn read_current_number(world_state: &impl KeySpace) -> Option<U256> {
    world_state.get_u256_le(&key::CURRENT_BLOCK_NUMBER)
}

/// Returns the hash of the current block. `None` when the key holds nothing
/// or fewer than 32 bytes; a longer value is read as its first 32 bytes.
pub fn read_current_hash(world_state: &impl KeySpace) -> Option<H256> {
    world_state
        .get_prefix_exact::<32>(&key::CURRENT_BLOCK_HASH)
        .map(H256)
}

#[cfg(test)]
pub fn read_tez_current_block(
    tez_world_state: &impl KeySpace,
) -> anyhow::Result<Vec<u8>> {
    tez_world_state.get(&key::CURRENT_BLOCK).ok_or_else(|| {
        anyhow::anyhow!("no current block under {}", tez_world_state.name())
    })
}

#[cfg(test)]
pub mod internal_for_tests {
    use tezos_ethereum::transaction::{TransactionHash, TransactionStatus};

    use crate::error::Error;

    use super::*;

    pub fn store_current_number(
        world_state: &mut impl KeySpace,
        number: U256,
    ) -> Result<(), crate::Error> {
        super::store_current_number(world_state, number)
    }

    /// Register `hash` as a recent block so [`super::is_recent_block_hash`] accepts it (test helper).
    pub fn register_live_block(
        world_state: &mut impl KeySpace,
        hash: &H256,
    ) -> Result<(), crate::Error> {
        world_state.set(&key::live_block(hash)?, b"")?;
        Ok(())
    }

    pub fn read_transaction_receipt(
        evm_world_state: &impl KeySpace,
        tx_hash: &TransactionHash,
    ) -> Result<TransactionReceipt, Error> {
        let not_found =
            || Error::RlpDecoderError(rlp::DecoderError::Custom("Receipt not found."));
        let bytes = evm_world_state
            .get(&key::CURRENT_BLOCK_TRANSACTIONS_RECEIPTS)
            .ok_or_else(not_found)?;
        let rlp = rlp::Rlp::new(&bytes);
        for i in 0..rlp.item_count()? {
            let receipt: TransactionReceipt = rlp.at(i)?.as_val()?;
            if &receipt.hash == tx_hash {
                return Ok(receipt);
            }
        }
        Err(not_found())
    }

    /// Reads status from the receipt in storage.
    pub fn read_transaction_receipt_status(
        evm_world_state: &impl KeySpace,
        tx_hash: &TransactionHash,
    ) -> Result<TransactionStatus, Error> {
        let receipt = read_transaction_receipt(evm_world_state, tx_hash)?;
        Ok(receipt.status)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::l2block::L2Block;
    use tezos_evm_runtime::runtime_keyspaces::MockRuntimeKeyspaces;
    use tezos_smart_rollup::types::Timestamp;
    use tezos_smart_rollup_host::path::{OwnedPath, RefPath};
    use tezos_smart_rollup_host::storage::StorageV1;
    use tezos_tezlink::block::TezBlock;
    use tezos_tezlink::protocol::{INITIAL_PROTOCOL, TARGET_TEZOS_PROTOCOL};

    /// Store a Michelson block at `number` and return its hash.
    fn store_tez_block(
        tez_world_state: &mut impl KeySpace,
        number: u32,
        maintain_live_blocks: bool,
    ) -> H256 {
        let previous_protocol = INITIAL_PROTOCOL;
        let current_protocol = TARGET_TEZOS_PROTOCOL;
        let block = TezBlock::new(
            previous_protocol,
            current_protocol,
            number.into(),
            Timestamp::from(number as i64),
            // Not the genesis hash, so `new` keeps the provided predecessor.
            H256::zero(),
            vec![],
            [number as u8; 32],
        )
        .expect("TezBlock::new");
        let block = L2Block::Tezlink(block);
        let hash = block.hash();
        store_current(tez_world_state, &block, maintain_live_blocks)
            .expect("store_current");
        hash
    }

    #[test]
    fn recent_branch_is_member_foreign_is_not() {
        let mut rk = MockRuntimeKeyspaces::default();
        let h0 = store_tez_block(rk.tez_world_state_mut(), 0, true);
        let h1 = store_tez_block(rk.tez_world_state_mut(), 1, true);

        assert!(is_recent_block_hash(rk.tez_world_state(), &h0).unwrap());
        assert!(is_recent_block_hash(rk.tez_world_state(), &h1).unwrap());
        // A branch that is not a recent block of this instance (the replay case) is not a member.
        assert!(
            !is_recent_block_hash(rk.tez_world_state(), &H256::from([0xABu8; 32]))
                .unwrap()
        );
    }

    #[test]
    fn block_leaving_the_window_is_evicted() {
        let mut rk = MockRuntimeKeyspaces::default();
        let mut hashes = Vec::new();
        // Store BLOCKS_STORED + 1 blocks; storing block BLOCKS_STORED evicts block 0.
        for number in 0..=(BLOCKS_STORED as u32) {
            hashes.push(store_tez_block(rk.tez_world_state_mut(), number, true));
        }

        // Block 0 fell out of the window and is no longer a valid branch, nor
        // indexed.
        assert!(!is_recent_block_hash(rk.tez_world_state(), &hashes[0]).unwrap());
        let index = |number: &str| {
            OwnedPath::try_from(format!("/tez/world_state/blocks/indexes/{number}"))
                .unwrap()
        };
        assert!(rk.host().store_has(&index("0")).unwrap().is_none());
        assert!(rk.host().store_has(&index("1")).unwrap().is_some());
        // The oldest still-in-window block and the latest one remain members.
        assert!(is_recent_block_hash(rk.tez_world_state(), &hashes[1]).unwrap());
        assert!(is_recent_block_hash(
            rk.tez_world_state(),
            &hashes[BLOCKS_STORED as usize]
        )
        .unwrap());
    }

    #[test]
    fn maintain_flag_false_skips_live_blocks() {
        // The EVM path (maintain_live_blocks = false) must not populate live_blocks.
        let mut rk = MockRuntimeKeyspaces::default();
        let hash = store_tez_block(rk.tez_world_state_mut(), 0, false);
        assert!(!is_recent_block_hash(rk.tez_world_state(), &hash).unwrap());
    }

    // The keys of this module resolve to the durable paths the block storage
    // always used: the values a keyspace writer stores are read back raw at
    // those absolute paths, so no stored block moved.
    #[test]
    fn block_storage_keys_resolve_to_the_historical_paths() {
        let mut rk = MockRuntimeKeyspaces::default();
        let hash = store_tez_block(rk.tez_world_state_mut(), 3, true);
        let evm_block = L2Block::Etherlink(Box::new(EthBlock::new(
            U256::from(5),
            vec![],
            Timestamp::from(5i64),
            H256::zero(),
            tezos_ethereum::Bloom::default(),
            vec![0u8; 32],
            vec![0u8; 32],
            vec![0u8; 32],
            U256::zero(),
            &tezos_ethereum::block::BlockConstants::dummy(),
            U256::zero(),
        )));
        store_current(rk.evm_world_state_mut(), &evm_block, false).unwrap();
        store_current_number(rk.evm_world_state_mut(), U256::from(7)).unwrap();
        store_current_transactions_receipts(rk.evm_world_state_mut(), &[]).unwrap();
        store_current_transactions_objects(rk.evm_world_state_mut(), &[]).unwrap();

        let raw = rk.host();
        assert_eq!(
            raw.store_read_all(&RefPath::assert_from(
                b"/evm/world_state/blocks/current/hash"
            ))
            .unwrap(),
            evm_block.hash().as_bytes()
        );
        assert!(raw
            .store_has(&RefPath::assert_from(
                b"/evm/world_state/blocks/current/block"
            ))
            .unwrap()
            .is_some());
        let evm_index = format!("/evm/world_state/blocks/indexes/{}", evm_block.number());
        assert_eq!(
            raw.store_read_all(&RefPath::assert_from(evm_index.as_bytes()))
                .unwrap(),
            evm_block.hash().as_bytes()
        );
        let mut number = [0u8; 32];
        U256::from(3).to_little_endian(&mut number);
        assert_eq!(
            raw.store_read_all(&RefPath::assert_from(
                b"/tez/world_state/blocks/current/number"
            ))
            .unwrap(),
            number
        );
        assert_eq!(
            raw.store_read_all(&RefPath::assert_from(
                b"/tez/world_state/blocks/current/hash"
            ))
            .unwrap(),
            hash.as_bytes()
        );
        assert!(raw
            .store_has(&RefPath::assert_from(
                b"/tez/world_state/blocks/current/block"
            ))
            .unwrap()
            .is_some());
        assert_eq!(
            raw.store_read_all(&RefPath::assert_from(
                b"/tez/world_state/blocks/indexes/3"
            ))
            .unwrap(),
            hash.as_bytes()
        );
        let live_block = format!("/tez/world_state/live_blocks/{}", hex::encode(hash));
        assert!(raw
            .store_has(&RefPath::assert_from(live_block.as_bytes()))
            .unwrap()
            .is_some());

        U256::from(7).to_little_endian(&mut number);
        assert_eq!(
            raw.store_read_all(&RefPath::assert_from(
                b"/evm/world_state/blocks/current/number"
            ))
            .unwrap(),
            number
        );
        for path in [
            b"/evm/world_state/blocks/current/transactions_receipts".as_slice(),
            b"/evm/world_state/blocks/current/transactions_objects",
        ] {
            assert!(raw
                .store_has(&RefPath::assert_from(path))
                .unwrap()
                .is_some());
        }
    }

    /// The `BLOCKHASH` opcode reads the index the block storage writes.
    #[test]
    fn the_blockhash_index_reads_what_the_block_storage_wrote() {
        let mut rk = MockRuntimeKeyspaces::default();
        let hash = store_tez_block(rk.tez_world_state_mut(), 3, false);
        assert_eq!(
            revm_etherlink::storage::block::get_block_hash(rk.tez_world_state(), 3)
                .unwrap()
                .as_slice(),
            hash.as_bytes()
        );
    }

    #[test]
    fn a_current_hash_of_another_length_reads_as_its_prefix_or_nothing() {
        let mut rk = MockRuntimeKeyspaces::default();
        let path = RefPath::assert_from(b"/evm/world_state/blocks/current/hash");
        rk.host_mut().store_write_all(&path, &[1u8; 31]).unwrap();
        assert_eq!(read_current_hash(rk.evm_world_state()), None);
        rk.host_mut().store_write_all(&path, &[2u8; 33]).unwrap();
        assert_eq!(
            read_current_hash(rk.evm_world_state()),
            Some(H256([2u8; 32]))
        );
    }
}
