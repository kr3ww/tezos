// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use primitive_types::{H256, U256};
use revm_etherlink::storage::block::BLOCKS_STORED;
use tezos_ethereum::{
    block::EthBlock,
    transaction::{TransactionObject, TransactionReceipt},
};
use tezos_evm_logging::{log, Level::Info};
use tezos_smart_rollup::host::RuntimeError;
use tezos_smart_rollup_host::path::{concat, Path, RefPath};
use tezos_smart_rollup_host::storage::StorageV1;
use tezos_smart_rollup_keyspace::{Key, KeySpace};
use tezos_storage::{read_u256_le, write_h256_be, write_u256_le};

use crate::{chains::ETHERLINK_SAFE_STORAGE_ROOT_PATH, l2block::L2Block};
use rlp::Encodable;

mod path {
    use tezos_smart_rollup_host::path::{concat, OwnedPath, Path, PathError, RefPath};

    const EVM_CURRENT_BLOCK_PATH: RefPath =
        RefPath::assert_from(b"/blocks/current/block");
    const EVM_CURRENT_BLOCK_TRANSACTIONS_OBJECTS: RefPath =
        RefPath::assert_from(b"/blocks/current/transactions_objects");
    const EVM_CURRENT_BLOCK_TRANSACTIONS_RECEIPTS: RefPath =
        RefPath::assert_from(b"/blocks/current/transactions_receipts");
    const EVM_CURRENT_BLOCK_NUMBER_PATH: RefPath =
        RefPath::assert_from(b"/blocks/current/number");
    const EVM_CURRENT_BLOCK_HASH_PATH: RefPath =
        RefPath::assert_from(b"/blocks/current/hash");
    const INDEXES_PATH: RefPath = RefPath::assert_from(b"/blocks/indexes");

    pub fn current_number(root: &impl Path) -> Result<OwnedPath, PathError> {
        concat(root, &EVM_CURRENT_BLOCK_NUMBER_PATH)
    }

    pub fn current_hash(root: &impl Path) -> Result<OwnedPath, PathError> {
        concat(root, &EVM_CURRENT_BLOCK_HASH_PATH)
    }

    pub fn current_block(root: &impl Path) -> Result<OwnedPath, PathError> {
        concat(root, &EVM_CURRENT_BLOCK_PATH)
    }

    pub fn current_block_transactions_objects(
        root: &impl Path,
    ) -> Result<OwnedPath, PathError> {
        concat(root, &EVM_CURRENT_BLOCK_TRANSACTIONS_OBJECTS)
    }

    pub fn current_block_transactions_receipts(
        root: &impl Path,
    ) -> Result<OwnedPath, PathError> {
        concat(root, &EVM_CURRENT_BLOCK_TRANSACTIONS_RECEIPTS)
    }

    pub fn block_indexes(root: &impl Path) -> Result<OwnedPath, PathError> {
        concat(root, &INDEXES_PATH)
    }
}

pub fn store_current<Host>(
    host: &mut Host,
    root: &impl Path,
    block: &L2Block,
) -> Result<(), crate::Error>
where
    Host: StorageV1,
{
    store_current_number(host, root, block.number())?;
    write_h256_be(host, &path::current_hash(root)?, block.hash())?;
    update_block_indexes(host, root, block)?;
    host.store_write_all(&path::current_block(root)?, &block.to_bytes())?;
    log!(
        Info,
        "Storing block {} at {} containing {} transaction(s) for {} gas used.",
        block.number(),
        block.timestamp(),
        block.number_of_transactions(),
        U256::to_string(&block.gas_used())
    );
    Ok(())
}

pub(crate) fn update_block_indexes(
    host: &mut impl StorageV1,
    root: &impl Path,
    block: &L2Block,
) -> Result<(), crate::Error> {
    let indexes_path = path::block_indexes(root)?;
    let block_number = block.number().as_u64();
    let full_path = concat(
        &indexes_path,
        &RefPath::assert_from(format!("/{block_number}").as_bytes()),
    )?;
    if let Some(old_block_number) = block_number.checked_sub(BLOCKS_STORED) {
        let old_path = concat(
            &indexes_path,
            &RefPath::assert_from(format!("/{old_block_number}").as_bytes()),
        )?;
        match host.store_delete(&old_path) {
            Ok(_) | Err(RuntimeError::PathNotFound) => {}
            Err(err) => return Err(err.into()),
        }
    }
    host.store_write_all(&full_path, block.hash().as_bytes())?;
    Ok(())
}

pub(crate) fn store_current_number(
    host: &mut impl StorageV1,
    root: &impl Path,
    number: U256,
) -> Result<(), crate::Error> {
    write_u256_le(host, &path::current_number(root)?, number)?;
    Ok(())
}

pub fn store_current_transactions_objects(
    host: &mut impl StorageV1,
    root: &impl Path,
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
    host.store_write_all(&path::current_block_transactions_objects(root)?, &bytes)?;
    Ok(())
}

pub fn store_current_transactions_receipts(
    host: &mut impl StorageV1,
    root: &impl Path,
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
    host.store_write_all(&path::current_block_transactions_receipts(root)?, &bytes)?;
    Ok(())
}

pub fn read_current_etherlink_block(
    host: &mut impl StorageV1,
) -> anyhow::Result<EthBlock> {
    let block_path = path::current_block(&ETHERLINK_SAFE_STORAGE_ROOT_PATH)?;
    let bytes = &host.store_read_all(&block_path)?;
    let block_from_bytes = EthBlock::from_bytes(bytes)?;
    Ok(block_from_bytes)
}

pub fn read_current_number(
    host: &impl StorageV1,
    root: &impl Path,
) -> Result<U256, crate::Error> {
    Ok(read_u256_le(host, &path::current_number(root)?)?)
}

pub fn read_current_hash(
    host: &impl StorageV1,
    root: &impl Path,
) -> Result<H256, crate::Error> {
    let hash_path = path::current_hash(root)?;
    let bytes = &host.store_read_all(&hash_path)?;
    if bytes.len() != 32 {
        return Err(crate::Error::InvalidConversion);
    }
    Ok(H256::from_slice(bytes))
}

// === `/tez/world_state` TezBlock storage via the `KeySpace` API ===
//
// The Michelson world state is addressed through the
// [`crate::chains::TEZ_WORLD_STATE_NAME`] keyspace. Each `Key` below
// reproduces, byte-for-byte, the durable path the generic `StorageV1` helpers
// above would compose under `/tez/world_state/tez_blocks`: the keyspace
// resolves `name + key` by plain path concatenation, e.g. `/tez/world_state`
// + `/tez_blocks/blocks/current/hash`.

const TEZ_CURRENT_NUMBER_KEY: &Key =
    &Key::from_static(b"/tez_blocks/blocks/current/number");
const TEZ_CURRENT_HASH_KEY: &Key = &Key::from_static(b"/tez_blocks/blocks/current/hash");
const TEZ_CURRENT_BLOCK_KEY: &Key =
    &Key::from_static(b"/tez_blocks/blocks/current/block");

fn tez_block_index_key(block_number: u64) -> Result<Key, crate::Error> {
    Key::from_bytes(format!("/tez_blocks/blocks/indexes/{block_number}").as_bytes())
        .map_err(|_| crate::Error::InvalidConversion)
}

/// Store `block` as the current TezBlock in the `/tez/world_state` keyspace
/// `ks`. Byte-compatible with [`store_current`] applied to the legacy
/// `/tez/world_state/tez_blocks` root.
pub fn store_tez_current_block(
    ks: &mut impl KeySpace,
    block: &L2Block,
) -> Result<(), crate::Error> {
    let mut number_le = [0u8; 32];
    block.number().to_little_endian(&mut number_le);
    ks.set(TEZ_CURRENT_NUMBER_KEY, number_le)?;
    ks.set(TEZ_CURRENT_HASH_KEY, block.hash().as_bytes())?;
    update_tez_block_indexes(ks, block)?;
    ks.set(TEZ_CURRENT_BLOCK_KEY, block.to_bytes())?;
    log!(
        Info,
        "Storing block {} at {} containing {} transaction(s) for {} gas used.",
        block.number(),
        block.timestamp(),
        block.number_of_transactions(),
        U256::to_string(&block.gas_used())
    );
    Ok(())
}

fn update_tez_block_indexes(
    ks: &mut impl KeySpace,
    block: &L2Block,
) -> Result<(), crate::Error> {
    let block_number = block.number().as_u64();
    if let Some(old_block_number) = block_number.checked_sub(BLOCKS_STORED) {
        // `delete` is a no-op on an absent key, matching the legacy
        // `PathNotFound`-tolerant `store_delete`.
        ks.delete(&tez_block_index_key(old_block_number)?);
    }
    ks.set(&tez_block_index_key(block_number)?, block.hash().as_bytes())?;
    Ok(())
}

/// Read the current TezBlock hash from the `/tez/world_state` keyspace `ks`.
/// Byte-compatible with [`read_current_hash`] applied to the legacy
/// `/tez/world_state/tez_blocks` root.
pub fn read_tez_current_hash(ks: &impl KeySpace) -> Result<H256, crate::Error> {
    match ks.get(TEZ_CURRENT_HASH_KEY) {
        Some(bytes) if bytes.len() == 32 => Ok(H256::from_slice(&bytes)),
        Some(_) => Err(crate::Error::InvalidConversion),
        None => Err(RuntimeError::PathNotFound.into()),
    }
}

#[cfg(test)]
pub fn read_tez_current_number(ks: &impl KeySpace) -> Result<U256, crate::Error> {
    match ks.get(TEZ_CURRENT_NUMBER_KEY) {
        Some(bytes) => Ok(U256::from_little_endian(&bytes)),
        None => Err(RuntimeError::PathNotFound.into()),
    }
}

#[cfg(test)]
pub fn read_tez_current_block(ks: &impl KeySpace) -> anyhow::Result<Vec<u8>> {
    ks.get(TEZ_CURRENT_BLOCK_KEY)
        .ok_or_else(|| anyhow::anyhow!("current TezBlock not found"))
}

#[cfg(test)]
pub mod internal_for_tests {
    use tezos_ethereum::transaction::{TransactionHash, TransactionStatus};

    use crate::{chains::ETHERLINK_SAFE_STORAGE_ROOT_PATH, error::Error};

    use super::*;

    pub fn store_current_number(
        host: &mut impl StorageV1,
        root: &impl Path,
        number: U256,
    ) -> Result<(), crate::Error> {
        super::store_current_number(host, root, number)
    }

    pub fn read_transaction_receipt(
        host: &mut impl StorageV1,
        tx_hash: &TransactionHash,
    ) -> Result<TransactionReceipt, Error> {
        let receipts_path =
            path::current_block_transactions_receipts(&ETHERLINK_SAFE_STORAGE_ROOT_PATH)?;
        let bytes = &host.store_read_all(&receipts_path)?;
        let rlp = rlp::Rlp::new(bytes);
        for i in 0..rlp.item_count()? {
            let receipt: TransactionReceipt = rlp.at(i)?.as_val()?;
            if &receipt.hash == tx_hash {
                return Ok(receipt);
            }
        }
        Err(Error::RlpDecoderError(rlp::DecoderError::Custom(
            "Receipt not found.",
        )))
    }

    /// Reads status from the receipt in storage.
    pub fn read_transaction_receipt_status<Host>(
        host: &mut Host,
        tx_hash: &TransactionHash,
    ) -> Result<TransactionStatus, Error>
    where
        Host: StorageV1,
    {
        let receipt = read_transaction_receipt(host, tx_hash)?;
        Ok(receipt.status)
    }
}
