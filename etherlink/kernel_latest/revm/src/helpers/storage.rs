// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use crate::error::EvmDbError;
use num_bigint::{BigInt, Sign};
use revm::primitives::{alloy_primitives::Keccak256, B256, U256};
use tezos_smart_rollup_host::{path::Path, runtime::RuntimeError, storage::StorageV1};
use tezos_smart_rollup_keyspace::{Key, KeySpace};

#[cfg(test)]
pub fn read_u64_le(host: &impl StorageV1, path: &impl Path) -> Result<u64, RuntimeError> {
    let mut bytes = [0; std::mem::size_of::<u64>()];
    host.store_read_slice(path, 0, bytes.as_mut_slice())?;
    Ok(u64::from_le_bytes(bytes))
}

pub fn read_u64_le_default(
    host: &impl StorageV1,
    path: &impl Path,
    default: u64,
) -> Result<u64, EvmDbError> {
    match host.store_read(path, 0, std::mem::size_of::<u64>()) {
        Ok(bytes) if bytes.len() == std::mem::size_of::<u64>() => {
            let actual = bytes.len();
            let bytes_array: [u8; std::mem::size_of::<u64>()] = bytes
                .try_into()
                .map_err(|_| EvmDbError::UnexpectedBytesLength {
                    expected: std::mem::size_of::<u64>(),
                    actual,
                })?;
            Ok(u64::from_le_bytes(bytes_array))
        }
        Ok(_) | Err(RuntimeError::PathNotFound) => Ok(default),
        Err(err) => Err(EvmDbError::Runtime(err)),
    }
}

pub fn read_u256_le_default(
    host: &impl StorageV1,
    path: &impl Path,
    default: U256,
) -> Result<U256, RuntimeError> {
    match host.store_read(path, 0, 32) {
        Ok(bytes) if bytes.len() == 32 => Ok(U256::from_le_slice(&bytes)),
        Ok(_) | Err(RuntimeError::PathNotFound) => Ok(default),
        Err(runtime_error) => Err(runtime_error),
    }
}

pub fn read_u256_be_default(
    host: &impl StorageV1,
    path: &impl Path,
    default: U256,
) -> Result<U256, RuntimeError> {
    match host.store_read(path, 0, 32) {
        Ok(bytes) if bytes.len() == 32 => Ok(U256::from_be_slice(&bytes)),
        Ok(_) | Err(RuntimeError::PathNotFound) => Ok(default),
        Err(runtime_error) => Err(runtime_error),
    }
}

pub fn read_b256_be_opt(
    host: &impl StorageV1,
    path: &impl Path,
) -> Result<Option<B256>, RuntimeError> {
    match host.store_read(path, 0, 32) {
        Ok(bytes) if bytes.len() == 32 => Ok(Some(B256::from_slice(&bytes))),
        Ok(_) | Err(RuntimeError::PathNotFound) => Ok(None),
        Err(runtime_error) => Err(runtime_error),
    }
}

pub fn read_b256_be_default(
    host: &impl StorageV1,
    path: &impl Path,
    default: B256,
) -> Result<B256, RuntimeError> {
    match read_b256_be_opt(host, path)? {
        Some(v) => Ok(v),
        None => Ok(default),
    }
}

/// Turn a `PathNotFound` error into success: deleting a node that does
/// not exist is a no-op.
pub fn allow_path_not_found(res: Result<(), RuntimeError>) -> Result<(), RuntimeError> {
    match res {
        Ok(()) | Err(RuntimeError::PathNotFound) => Ok(()),
        Err(err) => Err(err),
    }
}

pub fn write_u64_le(
    host: &mut impl StorageV1,
    path: &impl Path,
    value: u64,
) -> Result<(), RuntimeError> {
    host.store_write(path, value.to_le_bytes().as_slice(), 0)
}

pub fn write_u256_le(
    host: &mut impl StorageV1,
    path: &impl Path,
    value: U256,
) -> Result<(), RuntimeError> {
    host.store_write(path, &value.to_le_bytes::<{ U256::BYTES }>(), 0)
}

// === `/evm/eth_accounts` KeySpace access ===
//
// Consumers under `/evm/eth_accounts` address the root through the `KeySpace`
// API: a transiently-loaded keyspace named `/evm/eth_accounts` plus a relative
// `Key`. Because `KeySpace` resolves `name + key` by plain path concatenation,
// each relative key reproduces the exact durable path of the matching legacy
// `RefPath`, byte-for-byte. The encodings below are byte-identical to the
// `*_le`/`*_be` `StorageV1` helpers above — this byte-for-byte parity is the
// correctness contract for the cut-over.

/// Read a little-endian [`U256`] at `key`, returning `default` when the key is
/// absent or holds fewer than 32 bytes (matches [`read_u256_le_default`], which
/// decodes only when `store_read` returns a full 32 bytes).
pub fn ks_read_u256_le_default(ks: &impl KeySpace, key: &Key, default: U256) -> U256 {
    match ks.get_prefix_exact::<32>(key) {
        Some(buf) => U256::from_le_slice(&buf),
        None => default,
    }
}

/// Write a little-endian [`U256`] at `key` (byte-identical to [`write_u256_le`]).
pub fn ks_write_u256_le(
    ks: &mut impl KeySpace,
    key: &Key,
    value: U256,
) -> Result<(), EvmDbError> {
    ks.set(key, value.to_le_bytes::<{ U256::BYTES }>())
        .map_err(EvmDbError::from)
}

/// Read a big-endian [`U256`] at `key`, returning `default` when the key is
/// absent or holds fewer than 32 bytes (matches [`read_u256_be_default`]).
pub fn ks_read_u256_be_default(ks: &impl KeySpace, key: &Key, default: U256) -> U256 {
    match ks.get_prefix_exact::<32>(key) {
        Some(buf) => U256::from_be_slice(&buf),
        None => default,
    }
}

/// Write a big-endian [`U256`] at `key` (byte-identical to the storage-slot
/// write in `StorageAccount::set_storage`).
pub fn ks_write_u256_be(
    ks: &mut impl KeySpace,
    key: &Key,
    value: U256,
) -> Result<(), EvmDbError> {
    ks.set(key, value.to_be_bytes::<{ U256::BYTES }>())
        .map_err(EvmDbError::from)
}

/// Read a little-endian [`u64`] at `key`, returning `default` when the key is
/// absent or holds fewer than 8 bytes (matches [`read_u64_le_default`]).
pub fn ks_read_u64_le_default(ks: &impl KeySpace, key: &Key, default: u64) -> u64 {
    match ks.get_prefix_exact::<8>(key) {
        Some(buf) => u64::from_le_bytes(buf),
        None => default,
    }
}

/// Write a little-endian [`u64`] at `key` (byte-identical to [`write_u64_le`]).
pub fn ks_write_u64_le(
    ks: &mut impl KeySpace,
    key: &Key,
    value: u64,
) -> Result<(), EvmDbError> {
    ks.set(key, value.to_le_bytes()).map_err(EvmDbError::from)
}

/// Read a big-endian [`B256`] at `key`, returning `default` when the key is
/// absent or holds fewer than 32 bytes (matches [`read_b256_be_default`]).
pub fn ks_read_b256_be_default(ks: &impl KeySpace, key: &Key, default: B256) -> B256 {
    match ks.get_prefix_exact::<32>(key) {
        Some(buf) => B256::from(buf),
        None => default,
    }
}

pub fn bytes_hash(bytes: &[u8]) -> B256 {
    let mut keccak = Keccak256::new();
    keccak.update(bytes);
    keccak.finalize()
}

pub fn u256_to_le_bytes(value: primitive_types::U256) -> Vec<u8> {
    let mut bytes = vec![0u8; 32];
    value.to_little_endian(&mut bytes);
    bytes
}

pub fn u256_to_bigint(value: U256) -> BigInt {
    BigInt::from_bytes_be(Sign::Plus, &value.to_be_bytes::<{ U256::BYTES }>())
}
