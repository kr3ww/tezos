// SPDX-FileCopyrightText: 2023-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use primitive_types::H256;
use tezos_evm_logging::{log, Level::Info};
use tezos_smart_rollup_host::{
    path::{concat, OwnedPath, PathError, RefPath},
    runtime::{Runtime, RuntimeError},
};

use crate::{
    committee::TpkeCommittee, decryption_shares::TpkeDecryptionShares,
    error::TpkeFatalError,
};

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
/// Path for the TPKE config info for the given epoch
/// `/tpke/committee/<epoch>`
pub const CONFIG_PATH: RefPath = RefPath::assert_from(b"/tpke/config");
/// Path for the latest payload hash
pub const PAYLOAD_HASH_PATH: RefPath = RefPath::assert_from(b"/tpke/payload_hash");

/// Get the path corresponding to an index of H256
pub fn path_from_h256(hash: &H256) -> Result<OwnedPath, PathError> {
    let path_string = format!("/{}", hex::encode(hash));
    OwnedPath::try_from(path_string)
}

pub fn load_decryption_shares(
    host: &impl Runtime,
    bundle_hash: &H256,
) -> Result<Option<TpkeDecryptionShares>, TpkeFatalError> {
    if cfg!(feature = "benchmark") {
        let hash_2 =
            hex::decode(include_str!("../tests/mock_data/bundle_hash_2")).unwrap();
        if hash_2 == bundle_hash.0.to_vec() {
            log!(
                host,
                Info,
                "[Benchmarking] Using mocked decryption shares for bundle {}",
                bundle_hash
            );
            return Ok(Some(
                rlp::decode(
                    hex::decode(include_str!("../tests/mock_data/decryption_shares_2"))
                        .unwrap()
                        .as_slice(),
                )
                .unwrap(),
            ));
        }
        let hash_3 =
            hex::decode(include_str!("../tests/mock_data/bundle_hash_3")).unwrap();
        if hash_3 == bundle_hash.0.to_vec() {
            log!(
                host,
                Info,
                "[Benchmarking] Using mocked decryption shares for bundle {}",
                bundle_hash
            );
            return Ok(Some(
                rlp::decode(
                    hex::decode(include_str!("../tests/mock_data/decryption_shares_3"))
                        .unwrap()
                        .as_slice(),
                )
                .unwrap(),
            ));
        }
        log!(
            host,
            Info,
            "[Benchmarking] No decryption shares loaded for bundle {}",
            bundle_hash
        );
        return Ok(None);
    }

    let path = concat(&DECRYPTION_SHARES_PATH, &path_from_h256(bundle_hash)?)?;
    match host.store_read_all(&path) {
        Ok(bytes) => Ok(rlp::decode(&bytes[..]).ok()),
        Err(RuntimeError::PathNotFound) => Ok(None),
        Err(err) => Err(err.into()),
    }
}

pub fn save_decryption_shares(
    host: &mut impl Runtime,
    bundle_hash: &H256,
    shares: TpkeDecryptionShares,
) -> Result<(), TpkeFatalError> {
    let path = concat(&DECRYPTION_SHARES_PATH, &path_from_h256(bundle_hash)?)?;
    let data = rlp::encode(&shares);
    host.store_write_all(&path, &data).map_err(Into::into)
}

/// Return the pre-combined key given the bundle hash (assuming sequencer has provided that)
pub fn load_pre_combined_key(
    host: &impl Runtime,
    bundle_hash: &H256,
) -> Result<Option<Vec<u8>>, TpkeFatalError> {
    if cfg!(feature = "benchmark") {
        let hash_0 =
            hex::decode(include_str!("../tests/mock_data/bundle_hash_0")).unwrap();
        if hash_0 == bundle_hash.0.to_vec() {
            log!(
                host,
                Info,
                "[Benchmarking] Using mocked pre-combined key for bundle {}",
                bundle_hash
            );
            return Ok(Some(
                hex::decode(include_str!("../tests/mock_data/pre_combined_key_0"))
                    .unwrap(),
            ));
        }
        log!(
            host,
            Info,
            "[Benchmarking] Mocked pre-combined key undefined for bundle {}",
            bundle_hash
        );
        return Ok(None);
    }

    let path = concat(&PRE_COMBINED_KEYS_PATH, &path_from_h256(bundle_hash)?)?;
    match host.store_read_all(&path) {
        Ok(bytes) => {
            if bytes.len() != 32 {
                log!(
                    host,
                    Info,
                    "Invalid precombined key length: {} (bundle {})",
                    bytes.len(),
                    bundle_hash
                );
                Ok(None)
            } else {
                Ok(Some(bytes))
            }
        }
        Err(RuntimeError::PathNotFound) => Ok(None),
        Err(err) => Err(err.into()),
    }
}

pub fn save_pre_combined_key(
    host: &mut impl Runtime,
    bundle_hash: &H256,
    key: &[u8],
) -> Result<(), TpkeFatalError> {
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
) -> Result<Option<TpkeCommittee>, TpkeFatalError> {
    if cfg!(feature = "benchmark") {
        const COMMITTEE: &str = include_str!("../tests/mock_data/committee");
        log!(
            host,
            Info,
            "[Benchmarking] Using mocked committee for epoch {}",
            epoch
        );
        return Ok(Some(
            rlp::decode(hex::decode(COMMITTEE).unwrap().as_slice()).unwrap(),
        ));
    }

    let path = concat(&COMMITTEE_PATH, &path_from_u32(epoch)?)?;
    match host.store_read_all(&path) {
        Ok(bytes) => Ok(rlp::decode(&bytes[..]).ok()),
        Err(RuntimeError::PathNotFound) => Ok(None),
        Err(err) => Err(err.into()),
    }
}

#[cfg(test)]
pub fn save_committee(
    host: &mut impl Runtime,
    epoch: u32,
    committee: &TpkeCommittee,
) -> Result<(), TpkeFatalError> {
    let path = concat(&COMMITTEE_PATH, &path_from_u32(epoch)?)?;
    host.store_write_all(&path, &rlp::encode(committee))
        .map_err(Into::into)
}

pub fn load_payload_hash(host: &impl Runtime) -> Result<H256, TpkeFatalError> {
    match host.store_read_all(&PAYLOAD_HASH_PATH) {
        Ok(bytes) => Ok(H256::from_slice(&bytes)),
        Err(RuntimeError::PathNotFound) => Ok(H256::zero()),
        Err(err) => Err(err.into()),
    }
}

pub fn save_payload_hash(
    host: &mut impl Runtime,
    payload_hash: H256,
) -> Result<(), TpkeFatalError> {
    host.store_write_all(&PAYLOAD_HASH_PATH, payload_hash.as_bytes())
        .map_err(Into::into)
}
