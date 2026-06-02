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
use tezos_smart_rollup_keyspace::{Key, KeySpace, KeySpaceLoader};
use tezos_storage::{read_u256_le, write_h256_be, write_u256_le};

use crate::error::StorageError;
use crate::{chains::ETHERLINK_SAFE_STORAGE_ROOT_PATH, l2block::L2Block};
use rlp::Encodable;

/// `/tez/world_state`-relative root for the Tezlink block subtree. Resolves to
/// the former absolute `TEZ_BLOCKS_PATH` (`/tez/world_state/tez_blocks`), so the
/// keyspace-backed `tez_*` functions below write byte-identical durable state.
const TEZ_BLOCKS_RELATIVE: RefPath = RefPath::assert_from(b"/tez_blocks");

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

// --- KeySpace-backed Tezlink block storage (`/tez/world_state` keyspace) ---
//
// Phase 2 of the KeySpace consumer migration routes the `tez_blocks` subtree
// through the `/tez/world_state` keyspace via the transient load/use/drop
// pattern (the block `Snapshot` frees the live safe-root handle during the
// block, so a mid-`produce` load is allowed). Each `Key` is keyspace-relative
// (`/tez_blocks/...`) and resolves to the former absolute
// `/tez/world_state/tez_blocks/...` path, so the stored bytes are unchanged.

/// `set` `value` at the keyspace-relative key denoted by `path`.
fn ks_set(
    ks: &mut impl KeySpace,
    path: &impl Path,
    value: &[u8],
) -> Result<(), crate::Error> {
    let key = Key::from_bytes(path.as_bytes())
        .map_err(|e| StorageError::KeySpaceMsg(format!("invalid block key: {e:?}")))?;
    ks.set(key, value).map_err(crate::Error::from)
}

/// KeySpace counterpart of [`store_current_number`]: the block number as 32
/// little-endian bytes (matching `write_u256_le`).
fn tez_store_current_number(
    ks: &mut impl KeySpace,
    number: U256,
) -> Result<(), crate::Error> {
    let mut bytes = [0u8; 32];
    number.to_little_endian(&mut bytes);
    ks_set(ks, &path::current_number(&TEZ_BLOCKS_RELATIVE)?, &bytes)
}

/// KeySpace counterpart of [`update_block_indexes`]: record `block`'s hash at
/// `/tez_blocks/indexes/<number>` and evict the entry [`BLOCKS_STORED`] blocks
/// behind it (a missing eviction target is a no-op, as with the raw-host
/// `PathNotFound` tolerance).
fn tez_update_block_indexes(
    ks: &mut impl KeySpace,
    block: &L2Block,
) -> Result<(), crate::Error> {
    let indexes_path = path::block_indexes(&TEZ_BLOCKS_RELATIVE)?;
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
        let old_key = Key::from_bytes(old_path.as_bytes()).map_err(|e| {
            StorageError::KeySpaceMsg(format!("invalid index key: {e:?}"))
        })?;
        ks.delete(old_key);
    }
    ks_set(ks, &full_path, block.hash().as_bytes())
}

/// KeySpace counterpart of [`store_current`] for the Tezlink `tez_blocks`
/// subtree. Loads `/tez/world_state` transiently, writes the current number,
/// hash, index entry and serialized block, then drops the handle.
pub fn tez_store_current<Host>(
    host: &mut Host,
    block: &L2Block,
) -> Result<(), crate::Error>
where
    Host: StorageV1 + KeySpaceLoader,
{
    let mut tez = crate::storage::load_tez_world_state_keyspace(host)?;
    tez_store_current_number(&mut tez, block.number())?;
    ks_set(
        &mut tez,
        &path::current_hash(&TEZ_BLOCKS_RELATIVE)?,
        block.hash().as_bytes(),
    )?;
    tez_update_block_indexes(&mut tez, block)?;
    ks_set(
        &mut tez,
        &path::current_block(&TEZ_BLOCKS_RELATIVE)?,
        &block.to_bytes(),
    )?;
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

/// KeySpace counterpart of [`read_current_hash`] for the Tezlink `tez_blocks`
/// subtree. Returns [`PathNotFound`](RuntimeError::PathNotFound) when no block
/// has been stored yet, matching the raw-host variant so callers' fallbacks
/// (e.g. the genesis parent hash) are preserved.
pub fn tez_read_current_hash<Host>(host: &mut Host) -> Result<H256, crate::Error>
where
    Host: StorageV1 + KeySpaceLoader,
{
    let tez = crate::storage::load_tez_world_state_keyspace(host)?;
    let hash_path = path::current_hash(&TEZ_BLOCKS_RELATIVE)?;
    let key = Key::from_bytes(hash_path.as_bytes())
        .map_err(|e| StorageError::KeySpaceMsg(format!("invalid block key: {e:?}")))?;
    let bytes = tez
        .get(key)
        .ok_or(StorageError::Runtime(RuntimeError::PathNotFound))?;
    if bytes.len() != 32 {
        return Err(crate::Error::InvalidConversion);
    }
    Ok(H256::from_slice(&bytes))
}

#[cfg(test)]
pub fn read_tez_current_block(host: &mut impl StorageV1) -> anyhow::Result<Vec<u8>> {
    use crate::chains::TEZ_BLOCKS_PATH;
    let block_path = path::current_block(&TEZ_BLOCKS_PATH)?;
    let bytes = host.store_read_all(&block_path)?;
    Ok(bytes)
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
