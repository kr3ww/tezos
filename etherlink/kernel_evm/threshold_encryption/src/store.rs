// SPDX-FileCopyrightText: 2023-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use primitive_types::H256;
use tezos_evm_logging::{log, Level::Info};
use tezos_smart_rollup_host::{
    path::{concat, OwnedPath, PathError, RefPath},
    runtime::{Runtime, RuntimeError},
};

use crate::{error::TpkeError, TpkeCommittee, TpkeDecryptionShares};

/// Base path for pre-combined keys for the current blueprint:
/// `/tpke/pre_combined_keys/<bundle_hash>`
pub const PRE_COMBINED_KEYS_PATH: RefPath =
    RefPath::assert_from(b"/tpke/pre_combined_keys");
/// Base path for decryption shares for the current blueprint:
/// `/tpke/decryption_shares/<bundle_hash>`
pub const DECRYPTION_SHARES_PATH: RefPath =
    RefPath::assert_from(b"/tpke/decryption_shares");
/// Path for the TPKE committee info for the given epoch
/// `/tpke/committee/<epoch>`
pub const COMMITTEE_PATH: RefPath = RefPath::assert_from(b"/tpke/committee");

/// Get the path corresponding to an index of H256
pub fn path_from_h256(hash: &H256) -> Result<OwnedPath, PathError> {
    let path_string = format!("/{}", hex::encode(hash));
    OwnedPath::try_from(path_string)
}

pub fn load_decryption_shares(
    host: &impl Runtime,
    bundle_hash: &H256,
) -> Result<TpkeDecryptionShares, TpkeError> {
    if cfg!(feature = "benchmark") {
        const SHARES: &str = include_str!("./mock_data/decryption_shares");
        log!(host, Info, "[BENCHMARK] Using mocked decryption shares");
        return Ok(rlp::decode(hex::decode(SHARES).unwrap().as_slice()).unwrap());
    }

    let path = concat(&DECRYPTION_SHARES_PATH, &path_from_h256(bundle_hash)?)?;
    match host.store_read_all(&path) {
        Ok(bytes) => rlp::decode(&bytes[..]).map_err(TpkeError::DecryptionSharesDecode),
        Err(RuntimeError::PathNotFound) => Err(TpkeError::NoSymKeyShares(*bundle_hash)),
        Err(err) => Err(err.into()),
    }
}

pub fn save_decryption_shares(
    host: &mut impl Runtime,
    bundle_hash: &H256,
    shares: TpkeDecryptionShares,
) -> Result<(), TpkeError> {
    let path = concat(&DECRYPTION_SHARES_PATH, &path_from_h256(bundle_hash)?)?;
    let data = rlp::encode(&shares);
    host.store_write_all(&path, &data).map_err(Into::into)
}

/// Return the pre-combined key given the bundle hash (assuming sequencer has provided that)
pub fn load_pre_combined_key(
    host: &impl Runtime,
    bundle_hash: &H256,
) -> Result<Vec<u8>, TpkeError> {
    if cfg!(feature = "benchmark") {
        const PCK: &str = include_str!("./mock_data/pre_combined_key");
        log!(host, Info, "[BENCHMARK] Using mocked pre-combined key");
        return Ok(hex::decode(PCK).unwrap());
    }

    let path = concat(&PRE_COMBINED_KEYS_PATH, &path_from_h256(bundle_hash)?)?;
    match host.store_read_all(&path) {
        Ok(bytes) => {
            if bytes.len() != 32 {
                Err(TpkeError::InvalidPreCombinedKeyLen(bytes.len()))
            } else {
                Ok(bytes)
            }
        }
        Err(RuntimeError::PathNotFound) => Err(TpkeError::NoPreCombinedKey(*bundle_hash)),
        Err(err) => Err(err.into()),
    }
}

pub fn save_pre_combined_key(
    host: &mut impl Runtime,
    bundle_hash: &H256,
    key: &[u8],
) -> Result<(), TpkeError> {
    let path = concat(&PRE_COMBINED_KEYS_PATH, &path_from_h256(bundle_hash)?)?;
    host.store_write_all(&path, key).map_err(Into::into)
}

/// Get the path corresponding to an epoch
pub fn path_from_u32(index: u32) -> Result<OwnedPath, PathError> {
    let path_string = format!("/{}", index);
    OwnedPath::try_from(path_string)
}

pub fn load_committee(
    host: &impl Runtime,
    epoch: u32,
) -> Result<TpkeCommittee, TpkeError> {
    if cfg!(feature = "benchmark") {
        const COMMITTEE: &str = include_str!("./mock_data/committee");
        log!(host, Info, "[BENCHMARK] Using mocked committee");
        return Ok(rlp::decode(hex::decode(COMMITTEE).unwrap().as_slice()).unwrap());
    }

    let path = concat(&COMMITTEE_PATH, &path_from_u32(epoch)?)?;
    match host.store_read_all(&path) {
        Ok(bytes) => rlp::decode(&bytes[..]).map_err(TpkeError::CommitteeDecode),
        Err(RuntimeError::PathNotFound) => Err(TpkeError::CommitteeNotInitialized(epoch)),
        Err(err) => Err(err.into()),
    }
}
