// SPDX-FileCopyrightText: 2023 Functori <contact@functori.com>
// SPDX-FileCopyrightText: 2023 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2024 Trilitech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT
use crate::error::Error;
use crate::error::UpgradeProcessError::Fallback;
use crate::storage::{
    block_path, init_blocks_index, read_rlp, read_storage_version,
    store_block_by_hash_no_index, store_rlp, store_storage_version, STORAGE_VERSION,
};
use tezos_smart_rollup_host::runtime::Runtime;

use primitive_types::H256;

pub enum MigrationStatus {
    None,
    InProgress,
    Done,
}

use crate::indexable_storage::IndexableStorage;
use primitive_types::U256;
use tezos_ethereum::block::L2Block;
use tezos_smart_rollup_encoding::timestamp::Timestamp;

use anyhow::Context;
use tezos_evm_logging::{log, Level::*};

#[allow(dead_code)]
fn read_block<Host: Runtime>(
    host: &mut Host,
    blocks_index: &mut IndexableStorage,
    block_number: u64,
) -> anyhow::Result<L2Block> {
    let hash = H256::from_slice(&blocks_index.unsafe_get_value(host, block_number)?);
    let block_path = block_path(hash)?;
    let block = read_rlp(host, &block_path)?;
    Ok(block)
}

#[allow(dead_code)]
fn patch_block_no_debug<Host: Runtime>(
    host: &mut Host,
    block_number: U256,
    timestamp: Timestamp,
    parent_hash: H256,
    index: &mut IndexableStorage,
) -> anyhow::Result<()> {
    let block_index: u64 = block_number.as_u64();
    let block = read_block(host, index, block_index)?;
    let patched_block = L2Block::new(
        block_number,
        block.transactions,
        timestamp,
        parent_hash,
        block.logs_bloom,
        block.transactions_root,
        block.state_root,
        block.receipts_root,
        block.gas_used,
    );
    index.store_index(host, block_index, patched_block.hash.as_bytes())?;
    store_block_by_hash_no_index(host, &patched_block).context("store block by hash")
}

#[allow(dead_code)]
fn patch_block<Host: Runtime>(
    host: &mut Host,
    parent: L2Block,
    index: &mut IndexableStorage,
) -> anyhow::Result<L2Block> {
    let block_number = parent.number + U256::one();
    let block = read_block(host, index, block_number.as_u64())?;
    log!(
        host,
        Info,
        "Initial block at {}:\n{:?}",
        block_number,
        block
    );
    patch_block_no_debug(host, block_number, parent.timestamp, parent.hash, index)?;
    let patched_block = read_block(host, index, block_number.as_u64())?;
    log!(
        host,
        Info,
        "Patched block {}:\n{:?}",
        block_number,
        patched_block
    );
    Ok(patched_block)
}

use crate::blueprint_storage::*;
use tezos_smart_rollup_host::path::*;

fn _wipe_blueprints<Host: Runtime>(host: &mut Host) -> anyhow::Result<()> {
    let last_blueprint_number = read_last_blueprint_number(host)?;
    let next_blueprint = read_next_blueprint_number(host)?;
    let path = blueprint_path(next_blueprint)?;
    let tmp = concat(&RefPath::assert_from(b"/tmp"), &path)?;
    if host.store_move(&path, &tmp).is_err() {
        log!(
            host,
            Info,
            "Moving the next blueprint failed, but it can be expected."
        )
    };
    if let Err(e) = host.store_delete(&crate::blueprint_storage::EVM_BLUEPRINTS) {
        log!(host, Info, "Deleting the blueprints failed");
        return Err(e).context("store delete");
    };
    if host.store_move(&tmp, &path).is_err() {
        log!(
            host,
            Info,
            "Moving back the next blueprint failed, but it can be expected."
        );
    };
    store_last_blueprint_number(host, last_blueprint_number)
        .context("store last blueprint")
}

// The workflow for migration is the following:
//
// - bump `storage::STORAGE_VERSION` by one
// - fill the scope inside the conditional in `storage_migration` with all the
//   needed migration functions
// - compile the kernel and run all the E2E migration tests to make sure all the
//   data is still available from the EVM proxy-node.
//
// /!\
//     If the migration takes more than 999 reboots, we will lose the inbox
//     of a level. At least one reboot must be allocated to the stage one
//     to consume the inbox. Therefore, if the migration happens to take more
//     than 999 reboots, you have to rethink this. This limitation exists
//     because we consider that the inbox should not be collected during
//     a migration because it impacts the storage. We could in theory end up
//     in an inconsistent storage.
// /!\
//
fn migration<Host: Runtime>(host: &mut Host) -> anyhow::Result<MigrationStatus> {
    let current_version = read_storage_version(host)?;
    if STORAGE_VERSION == current_version + 1 {
        // MIGRATION CODE - START
        let mut index = init_blocks_index()?;
        log!(host, Info, "Reading block 810");
        let block_813 = read_block(host, &mut index, 1232813)?;
        log!(host, Info, "Block 813: {:?}", block_813);
        let block_814 = read_block(host, &mut index, 1232814)?;
        log!(host, Info, "Block 814: {:?}", block_814);
        let patched_block_814 = L2Block {
            parent_hash: block_813.hash,
            ..block_814
        };
        let path_814 = block_path(patched_block_814.hash)?;
        store_rlp(&patched_block_814, host, &path_814)?;
        log!(host, Info, "Block 814 replaced by: {:?}", patched_block_814);

        // MIGRATION CODE - END
        store_storage_version(host, STORAGE_VERSION)?;
        return Ok(MigrationStatus::Done);
    }
    Ok(MigrationStatus::None)
}

pub fn storage_migration<Host: Runtime>(
    host: &mut Host,
) -> Result<MigrationStatus, Error> {
    let migration_result = migration(host);
    migration_result.map_err(|_| Error::UpgradeError(Fallback))
}
