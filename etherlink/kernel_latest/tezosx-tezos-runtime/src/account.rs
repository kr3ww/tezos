// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use primitive_types::U256;
use rlp::{Decodable, Encodable, Rlp};
use tezos_crypto_rs::{public_key::PublicKey, public_key_hash::PublicKeyHash};
use tezos_data_encoding::{enc::BinWriter, nom::NomReader, types::Narith};
use tezos_ethereum::rlp_helpers::{
    append_u256_le, append_u64_le, decode_field_u256_le, decode_field_u64_le,
};
use tezos_execution::account_storage::{
    Manager, TezlinkAccount, TezosImplicitAccount as TezosImplicitAccountTrait,
};
use tezos_execution::{
    storage_read_cost_milligas, storage_write_cost_milligas, MeteredStorageError,
    TezlinkOperationGas,
};
use tezos_protocol::contract::Contract;
use tezos_smart_rollup_host::storage::StorageV1;
use tezos_smart_rollup_host::{
    path::{concat, OwnedPath, RefPath},
    runtime::{RuntimeError, ValueType},
};
use tezosx_interfaces::{Origin, TezosXRuntimeError};

// Path where Tezos accounts are stored.
pub(crate) const TEZOS_ACCOUNTS_PATH: RefPath =
    RefPath::assert_from(b"/tez/tez_accounts/tezosx");

// Path where all the infos of a Tezos contract are stored under the same key.
// This path must contains balance, nonce and optionally a revealed public key.
const INFO_PATH: RefPath = RefPath::assert_from(b"/info");

/// Sibling path that holds the classification record. Used by both
/// implicit and originated KT1 accounts: the segment is appended to
/// whichever account prefix the caller already has, and the resulting
/// path lives next to the rest of the account state.
pub(crate) const ORIGIN_PATH: RefPath = RefPath::assert_from(b"/origin");

pub fn narith_to_u256(
    narith: &Narith,
) -> Result<primitive_types::U256, TezosXRuntimeError> {
    let bytes = narith.0.to_bytes_be();
    if bytes.len() <= 32 {
        Ok(primitive_types::U256::from_big_endian(&bytes))
    } else {
        Err(TezosXRuntimeError::ConversionError(
            "Narith value too large to fit in U256".to_string(),
        ))
    }
}

pub fn u256_to_narith(value: &primitive_types::U256) -> Narith {
    let mut bytes = [0u8; 32];
    value.to_big_endian(&mut bytes);
    Narith(num_bigint::BigUint::from_bytes_be(&bytes))
}

// Used as a value for the durable storage.
#[derive(Debug, Eq, PartialEq, Clone, Default)]
pub struct TezosAccountInfo {
    pub balance: U256,
    pub nonce: u64,
    pub pub_key: Option<PublicKey>,
}

impl Encodable for TezosAccountInfo {
    fn rlp_append(&self, s: &mut rlp::RlpStream) {
        s.begin_list(3);
        append_u256_le(s, &self.balance);
        append_u64_le(s, &self.nonce);
        match &self.pub_key {
            Some(pub_key) => s.append(&pub_key.to_b58check().as_bytes()),
            None => s.append_empty_data(),
        };
    }
}

impl Decodable for TezosAccountInfo {
    fn decode(rlp: &Rlp) -> Result<Self, rlp::DecoderError> {
        if !rlp.is_list() {
            return Err(rlp::DecoderError::RlpExpectedToBeList);
        }
        if rlp.item_count()? != 3 {
            return Err(rlp::DecoderError::RlpIncorrectListLen);
        }
        let mut it = rlp.iter();
        let balance_decoder = it.next().ok_or(rlp::DecoderError::RlpExpectedToBeList)?;
        let balance = decode_field_u256_le(&balance_decoder, "balance")?;
        let nonce_decoder = it.next().ok_or(rlp::DecoderError::RlpExpectedToBeList)?;
        let nonce = decode_field_u64_le(&nonce_decoder, "nonce")?;
        let pub_key_decoder = it.next().ok_or(rlp::DecoderError::RlpExpectedToBeList)?;
        let pub_key: Option<PublicKey> = if pub_key_decoder.is_empty() {
            None
        } else {
            let vec: Vec<u8> = pub_key_decoder.as_val()?;
            let s: String = String::from_utf8(vec).map_err(|_| {
                rlp::DecoderError::Custom("Invalid public key (not a string)")
            })?;
            let pub_key = PublicKey::from_b58check(&s).map_err(|_| {
                rlp::DecoderError::Custom("Invalid public key (b58check)")
            })?;
            Some(pub_key)
        };

        Ok(TezosAccountInfo {
            balance,
            nonce,
            pub_key,
        })
    }
}

/// Path of the durable storage subtree for an implicit account. The
/// info RLP record sits under this prefix at the info segment; the
/// classification record sits at the origin segment.
pub fn path_to_implicit_account_prefix(
    pub_key_hash: &PublicKeyHash,
) -> Result<OwnedPath, TezosXRuntimeError> {
    let address_path: Vec<u8> = format!("/{pub_key_hash}").into();
    let address_path = OwnedPath::try_from(address_path)
        .map_err(|e| TezosXRuntimeError::Custom(e.to_string()))?;
    Ok(concat(&TEZOS_ACCOUNTS_PATH, &address_path)?)
}

pub fn path_to_tezos_account(
    pub_key_hash: &PublicKeyHash,
) -> Result<OwnedPath, TezosXRuntimeError> {
    let prefix = path_to_implicit_account_prefix(pub_key_hash)?;
    Ok(concat(&prefix, &INFO_PATH)?)
}

pub fn get_tezos_account_info(
    host: &impl StorageV1,
    pub_key_hash: &PublicKeyHash,
) -> Result<Option<TezosAccountInfo>, TezosXRuntimeError> {
    let path =
        path_to_tezos_account(pub_key_hash).map_err(|_| RuntimeError::PathNotFound)?;
    match host.store_read_all(&path) {
        Ok(bytes) => {
            let account_info = TezosAccountInfo::decode(&Rlp::new(&bytes))
                .map_err(|_| RuntimeError::DecodingError)?;
            Ok(Some(account_info))
        }
        Err(RuntimeError::PathNotFound) => Ok(None),
        Err(err) => Err(TezosXRuntimeError::Runtime(err)),
    }
}

pub fn get_tezos_account_info_or_init(
    host: &mut impl StorageV1,
    pub_key_hash: &PublicKeyHash,
) -> Result<TezosAccountInfo, TezosXRuntimeError> {
    match get_tezos_account_info(host, pub_key_hash)? {
        Some(info) => Ok(info),
        None => Ok(TezosAccountInfo::default()),
    }
}

pub fn set_tezos_account_info(
    host: &mut impl StorageV1,
    pub_key_hash: &PublicKeyHash,
    info: TezosAccountInfo,
) -> Result<(), TezosXRuntimeError> {
    let path =
        path_to_tezos_account(pub_key_hash).map_err(|_| RuntimeError::PathNotFound)?;
    let value = &info.rlp_bytes();
    Ok(host.store_write(&path, value, 0)?)
}

/// Metered counterpart of [`get_tezos_account_info`]. Charges one
/// durable-store read against the operation gas tracker — sized by
/// the bytes at `/info` (zero on `PathNotFound`) — before performing
/// the read.
pub fn get_tezos_account_info_metered(
    operation_gas: &mut TezlinkOperationGas,
    host: &impl StorageV1,
    pub_key_hash: &PublicKeyHash,
) -> Result<Option<TezosAccountInfo>, MeteredStorageError> {
    let path = path_to_tezos_account(pub_key_hash)
        .map_err(|_| MeteredStorageError::from(RuntimeError::PathNotFound))?;
    let payload_bytes = match host.store_value_size(&path) {
        Ok(n) => n as u64,
        Err(RuntimeError::PathNotFound) => 0,
        Err(err) => return Err(err.into()),
    };
    operation_gas.cast_and_consume_milligas(storage_read_cost_milligas(payload_bytes))?;
    match host.store_read_all(&path) {
        Ok(bytes) => {
            let info = TezosAccountInfo::decode(&Rlp::new(&bytes)).map_err(|_| {
                MeteredStorageError::Storage(tezos_storage::error::Error::Runtime(
                    RuntimeError::DecodingError,
                ))
            })?;
            Ok(Some(info))
        }
        Err(RuntimeError::PathNotFound) => Ok(None),
        Err(err) => Err(err.into()),
    }
}

/// Metered counterpart of [`get_tezos_account_info_or_init`].
pub fn get_tezos_account_info_or_init_metered(
    operation_gas: &mut TezlinkOperationGas,
    host: &mut impl StorageV1,
    pub_key_hash: &PublicKeyHash,
) -> Result<TezosAccountInfo, MeteredStorageError> {
    Ok(
        get_tezos_account_info_metered(operation_gas, host, pub_key_hash)?
            .unwrap_or_default(),
    )
}

/// Metered counterpart of [`set_tezos_account_info`]. Charges one
/// durable-store write against the operation gas tracker — sized by
/// the encoded payload — before performing the write.
pub fn set_tezos_account_info_metered(
    operation_gas: &mut TezlinkOperationGas,
    host: &mut impl StorageV1,
    pub_key_hash: &PublicKeyHash,
    info: TezosAccountInfo,
) -> Result<(), MeteredStorageError> {
    let path = path_to_tezos_account(pub_key_hash)
        .map_err(|_| MeteredStorageError::from(RuntimeError::PathNotFound))?;
    let value = info.rlp_bytes();
    operation_gas
        .cast_and_consume_milligas(storage_write_cost_milligas(value.len() as u64))?;
    host.store_write(&path, &value, 0)?;
    Ok(())
}

/// Read the classification record stored at the origin path under the
/// given account path. The same shape applies to implicit and to
/// originated KT1 accounts: the classification sits next to whatever
/// state belongs to that account kind. A convenience wrapper for
/// implicit accounts is `get_origin_for_implicit`.
pub fn get_origin_at(
    host: &impl StorageV1,
    account_path: &OwnedPath,
) -> Result<Option<Origin>, TezosXRuntimeError> {
    let path = concat(account_path, &ORIGIN_PATH)?;
    match host.store_read_all(&path) {
        Ok(bytes) => {
            let (rest, origin) = Origin::nom_read(&bytes).map_err(|_| {
                TezosXRuntimeError::ConversionError("Invalid origin encoding".to_string())
            })?;
            if !rest.is_empty() {
                return Err(TezosXRuntimeError::ConversionError(
                    "Trailing bytes after origin encoding".to_string(),
                ));
            }
            Ok(Some(origin))
        }
        Err(RuntimeError::PathNotFound) => Ok(None),
        Err(err) => Err(TezosXRuntimeError::Runtime(err)),
    }
}

/// Write the classification record at the origin path under the given account path.
pub fn set_origin_at(
    host: &mut impl StorageV1,
    account_path: &OwnedPath,
    origin: &Origin,
) -> Result<(), TezosXRuntimeError> {
    let path = concat(account_path, &ORIGIN_PATH)?;
    let mut buf = Vec::new();
    origin.bin_write(&mut buf).map_err(|e| {
        TezosXRuntimeError::ConversionError(format!("encoding Origin failed: {e}"))
    })?;
    Ok(host.store_write(&path, &buf, 0)?)
}

/// Metered counterpart of [`get_origin_at`]. Charges one durable-store
/// read whose payload is the bytes-at-path (zero on `PathNotFound`)
/// against the caller's `remaining` milligas budget before performing
/// the read. Mirrors the byte-accurate envelope applied by the metered
/// wrappers in `tezos_execution`.
pub fn get_origin_at_metered(
    host: &impl StorageV1,
    account_path: &OwnedPath,
    remaining: &mut u64,
) -> Result<Option<Origin>, TezosXRuntimeError> {
    let path = concat(account_path, &ORIGIN_PATH)?;
    let payload_bytes = match host.store_value_size(&path) {
        Ok(n) => n as u64,
        Err(RuntimeError::PathNotFound) => 0,
        Err(err) => return Err(TezosXRuntimeError::Runtime(err)),
    };
    consume_storage_milligas(
        remaining,
        tezos_execution::storage_read_cost_milligas(payload_bytes),
    )?;
    get_origin_at(host, account_path)
}

/// Metered counterpart of [`set_origin_at`]. Encodes the origin to
/// learn the payload size, charges one durable-store write against the
/// caller's `remaining` milligas budget, then performs the write.
pub fn set_origin_at_metered(
    host: &mut impl StorageV1,
    account_path: &OwnedPath,
    origin: &Origin,
    remaining: &mut u64,
) -> Result<(), TezosXRuntimeError> {
    let path = concat(account_path, &ORIGIN_PATH)?;
    let mut buf = Vec::new();
    origin.bin_write(&mut buf).map_err(|e| {
        TezosXRuntimeError::ConversionError(format!("encoding Origin failed: {e}"))
    })?;
    consume_storage_milligas(
        remaining,
        tezos_execution::storage_write_cost_milligas(buf.len() as u64),
    )?;
    Ok(host.store_write(&path, &buf, 0)?)
}

/// Metered counterpart of [`StorageV1::store_has`] used by the alias
/// materialization path to check forwarder existence. Charges the
/// per-read base only (no payload bytes transferred).
pub fn store_has_metered(
    host: &impl StorageV1,
    path: &impl tezos_smart_rollup_host::path::Path,
    remaining: &mut u64,
) -> Result<Option<ValueType>, TezosXRuntimeError> {
    consume_storage_milligas(remaining, tezos_execution::storage_read_cost_milligas(0))?;
    Ok(host.store_has(path)?)
}

fn consume_storage_milligas(
    remaining: &mut u64,
    cost: u64,
) -> Result<(), TezosXRuntimeError> {
    *remaining = remaining
        .checked_sub(cost)
        .ok_or_else(|| TezosXRuntimeError::Custom("Out of gas".to_string()))?;
    Ok(())
}

/// Read the classification record for an implicit account. Returns
/// None when the path is absent, which is the unrecorded state from
/// the RFC.
pub fn get_origin_for_implicit(
    host: &impl StorageV1,
    pub_key_hash: &PublicKeyHash,
) -> Result<Option<Origin>, TezosXRuntimeError> {
    let prefix = path_to_implicit_account_prefix(pub_key_hash)?;
    get_origin_at(host, &prefix)
}

/// Write the classification record for an implicit account.
pub fn set_origin_for_implicit(
    host: &mut impl StorageV1,
    pub_key_hash: &PublicKeyHash,
    origin: &Origin,
) -> Result<(), TezosXRuntimeError> {
    let prefix = path_to_implicit_account_prefix(pub_key_hash)?;
    set_origin_at(host, &prefix, origin)
}

/// Metered counterpart of [`set_origin_for_implicit`].
pub fn set_origin_for_implicit_metered(
    operation_gas: &mut TezlinkOperationGas,
    host: &mut impl StorageV1,
    pub_key_hash: &PublicKeyHash,
    origin: &Origin,
) -> Result<(), MeteredStorageError> {
    let prefix = path_to_implicit_account_prefix(pub_key_hash)
        .map_err(|_| MeteredStorageError::from(RuntimeError::PathNotFound))?;
    let path = concat(&prefix, &ORIGIN_PATH)?;
    let mut buf = Vec::new();
    origin.bin_write(&mut buf).map_err(|e| {
        MeteredStorageError::Storage(tezos_storage::error::Error::BinWriteError(format!(
            "{e}"
        )))
    })?;
    operation_gas
        .cast_and_consume_milligas(storage_write_cost_milligas(buf.len() as u64))?;
    host.store_write(&path, &buf, 0)?;
    Ok(())
}

pub struct TezosImplicitAccount {
    pub(crate) pkh: PublicKeyHash,
    pub(crate) path: OwnedPath,
}

impl TezlinkAccount for TezosImplicitAccount {
    fn path(&self) -> &OwnedPath {
        &self.path
    }

    fn contract(&self) -> Contract {
        Contract::Implicit(self.pkh.clone())
    }

    fn balance(
        &self,
        host: &impl StorageV1,
    ) -> Result<Narith, tezos_storage::error::Error> {
        match get_tezos_account_info(host, &self.pkh) {
            Ok(Some(info)) => Ok(u256_to_narith(&info.balance)),
            Ok(None) => Ok(Narith::from(0u64)),
            Err(e) => Err(tezos_storage::error::Error::TcError(format!("{e}"))),
        }
    }

    fn set_balance(
        &self,
        host: &mut impl StorageV1,
        balance: &Narith,
    ) -> Result<(), tezos_storage::error::Error> {
        let mut info = get_tezos_account_info_or_init(host, &self.pkh)
            .map_err(|e| tezos_storage::error::Error::TcError(format!("{e}")))?;
        info.balance = narith_to_u256(balance)
            .map_err(|e| tezos_storage::error::Error::TcError(format!("{e}")))?;
        set_tezos_account_info(host, &self.pkh, info)
            .map_err(|e| tezos_storage::error::Error::TcError(format!("{e}")))
    }

    fn balance_metered(
        &self,
        operation_gas: &mut TezlinkOperationGas,
        host: &impl StorageV1,
    ) -> Result<Narith, MeteredStorageError> {
        match get_tezos_account_info_metered(operation_gas, host, &self.pkh)? {
            Some(info) => Ok(u256_to_narith(&info.balance)),
            None => Ok(Narith::from(0u64)),
        }
    }

    fn set_balance_metered(
        &self,
        operation_gas: &mut TezlinkOperationGas,
        host: &mut impl StorageV1,
        balance: &Narith,
    ) -> Result<(), MeteredStorageError> {
        let mut info =
            get_tezos_account_info_or_init_metered(operation_gas, host, &self.pkh)?;
        info.balance = narith_to_u256(balance).map_err(|e| {
            MeteredStorageError::Storage(tezos_storage::error::Error::TcError(format!(
                "{e}"
            )))
        })?;
        set_tezos_account_info_metered(operation_gas, host, &self.pkh, info)
    }
}

impl TezosImplicitAccountTrait for TezosImplicitAccount {
    fn pkh(&self) -> &PublicKeyHash {
        &self.pkh
    }

    fn counter(
        &self,
        host: &impl StorageV1,
    ) -> Result<Narith, tezos_storage::error::Error> {
        match get_tezos_account_info(host, &self.pkh) {
            Ok(Some(info)) => Ok(Narith::from(info.nonce)),
            Ok(None) => Ok(Narith::from(0u64)),
            Err(e) => Err(tezos_storage::error::Error::NomReadError(format!("{e}"))),
        }
    }

    fn set_counter(
        &self,
        host: &mut impl StorageV1,
        counter: &Narith,
    ) -> Result<(), tezos_storage::error::Error> {
        let mut info = get_tezos_account_info_or_init(host, &self.pkh)
            .map_err(|e| tezos_storage::error::Error::NomReadError(format!("{e}")))?;
        info.nonce = counter
            .0
            .clone()
            .try_into()
            .map_err(|e| tezos_storage::error::Error::NomReadError(format!("{e}")))?;
        set_tezos_account_info(host, &self.pkh, info)
            .map_err(|e| tezos_storage::error::Error::NomReadError(format!("{e}")))
    }

    fn manager(
        &self,
        host: &impl StorageV1,
    ) -> Result<Manager, tezos_storage::error::Error> {
        let info = get_tezos_account_info(host, &self.pkh)
            .map_err(|e| tezos_storage::error::Error::NomReadError(format!("{e}")))?;
        match info {
            Some(info) => match info.pub_key {
                Some(pk) => Ok(Manager::Revealed(pk)),
                None => Ok(Manager::NotRevealed(self.pkh.clone())),
            },
            None => Ok(Manager::NotRevealed(self.pkh.clone())),
        }
    }

    fn set_manager_pk_hash_internal(
        &self,
        _host: &mut impl StorageV1,
        _public_key_hash: &PublicKeyHash,
    ) -> Result<(), tezos_storage::error::Error> {
        // In TezosX, we do not need this function which is used in Tezlink
        // only for backward compatibility.
        Ok(())
    }

    fn set_manager_public_key(
        &self,
        host: &mut impl StorageV1,
        public_key: &tezos_smart_rollup::types::PublicKey,
    ) -> Result<(), tezos_storage::error::Error> {
        let mut info = get_tezos_account_info_or_init(host, &self.pkh)
            .map_err(|e| tezos_storage::error::Error::NomReadError(format!("{e}")))?;
        info.pub_key = Some(public_key.clone());
        set_tezos_account_info(host, &self.pkh, info)
            .map_err(|e| tezos_storage::error::Error::NomReadError(format!("{e}")))?;
        // Reveal is the sole writer here, and the protocol rejects a
        // second reveal on the same account. Write unconditionally.
        set_origin_for_implicit(host, &self.pkh, &Origin::Native)
            .map_err(|e| tezos_storage::error::Error::NomReadError(format!("{e}")))?;
        Ok(())
    }

    fn allocated(
        &self,
        host: &impl StorageV1,
    ) -> Result<bool, tezos_storage::error::Error> {
        match get_tezos_account_info(host, &self.pkh) {
            Ok(Some(_)) => Ok(true),
            Ok(None) => Ok(false),
            Err(e) => Err(tezos_storage::error::Error::NomReadError(format!("{e}"))),
        }
    }

    fn counter_metered(
        &self,
        operation_gas: &mut TezlinkOperationGas,
        host: &impl StorageV1,
    ) -> Result<Narith, MeteredStorageError> {
        match get_tezos_account_info_metered(operation_gas, host, &self.pkh)? {
            Some(info) => Ok(Narith::from(info.nonce)),
            None => Ok(Narith::from(0u64)),
        }
    }

    fn set_counter_metered(
        &self,
        operation_gas: &mut TezlinkOperationGas,
        host: &mut impl StorageV1,
        counter: &Narith,
    ) -> Result<(), MeteredStorageError> {
        let mut info =
            get_tezos_account_info_or_init_metered(operation_gas, host, &self.pkh)?;
        info.nonce = counter.0.clone().try_into().map_err(|e| {
            MeteredStorageError::Storage(tezos_storage::error::Error::NomReadError(
                format!("{e}"),
            ))
        })?;
        set_tezos_account_info_metered(operation_gas, host, &self.pkh, info)
    }

    fn manager_metered(
        &self,
        operation_gas: &mut TezlinkOperationGas,
        host: &impl StorageV1,
    ) -> Result<Manager, MeteredStorageError> {
        let info = get_tezos_account_info_metered(operation_gas, host, &self.pkh)?;
        Ok(match info {
            Some(info) => match info.pub_key {
                Some(pk) => Manager::Revealed(pk),
                None => Manager::NotRevealed(self.pkh.clone()),
            },
            None => Manager::NotRevealed(self.pkh.clone()),
        })
    }

    fn set_manager_pk_hash_internal_metered(
        &self,
        _operation_gas: &mut TezlinkOperationGas,
        _host: &mut impl StorageV1,
        _public_key_hash: &PublicKeyHash,
    ) -> Result<(), MeteredStorageError> {
        // Mirrors the unmetered no-op override above: TezosX stores the
        // manager state inside the `/info` RLP blob, set alongside the
        // public key by `set_manager_public_key_metered`.
        Ok(())
    }

    fn set_manager_public_key_metered(
        &self,
        operation_gas: &mut TezlinkOperationGas,
        host: &mut impl StorageV1,
        public_key: &tezos_smart_rollup::types::PublicKey,
    ) -> Result<(), MeteredStorageError> {
        let mut info =
            get_tezos_account_info_or_init_metered(operation_gas, host, &self.pkh)?;
        info.pub_key = Some(public_key.clone());
        set_tezos_account_info_metered(operation_gas, host, &self.pkh, info)?;
        // Reveal is the sole writer here, and the protocol rejects a
        // second reveal on the same account. Write unconditionally.
        set_origin_for_implicit_metered(operation_gas, host, &self.pkh, &Origin::Native)
    }

    fn allocated_metered(
        &self,
        operation_gas: &mut TezlinkOperationGas,
        host: &impl StorageV1,
    ) -> Result<bool, MeteredStorageError> {
        Ok(get_tezos_account_info_metered(operation_gas, host, &self.pkh)?.is_some())
    }
}

#[cfg(test)]
mod tests {
    use std::str::FromStr;

    use crate::account::narith_to_u256;
    use primitive_types::U256;
    use tezos_data_encoding::types::Narith;

    #[test]
    fn convert_narith_u256() {
        let narith = Narith::from(123456789u64);
        let u256_value = narith_to_u256(&narith).unwrap();
        assert_eq!(u256_value.low_u64(), 123456789u64);
    }

    #[test]
    fn convert_u256_narith() {
        let big_value = U256::from_dec_str("123456789012345678901234567890").unwrap();
        let narith_value = super::u256_to_narith(&big_value);
        let expected_narith = Narith(
            num_bigint::BigUint::from_str("123456789012345678901234567890").unwrap(),
        );
        assert_eq!(narith_value, expected_narith);
    }

    #[test]
    fn narith_u256_overflow() {
        let u256_value = U256::MAX;
        let narith_value = super::u256_to_narith(&u256_value);
        let narith_value = Narith(narith_value.0 + num_bigint::BigUint::from(1u64));
        let _ = narith_to_u256(&narith_value).expect_err("Should error on overflow");
    }

    #[test]
    fn origin_at_path_roundtrip() {
        use crate::account::{get_origin_at, set_origin_at};
        use tezos_evm_runtime::runtime::MockKernelHost;
        use tezos_smart_rollup_host::path::{OwnedPath, RefPath};
        use tezosx_interfaces::{AliasInfo, Origin, RuntimeId};

        let mut host = MockKernelHost::default();
        let path: OwnedPath =
            RefPath::assert_from(b"/test/some/originated/account").into();

        // An absent path returns no value.
        assert!(get_origin_at(&host, &path).unwrap().is_none());

        // The native variant round-trips.
        set_origin_at(&mut host, &path, &Origin::Native).unwrap();
        assert_eq!(get_origin_at(&host, &path).unwrap(), Some(Origin::Native));

        // The alias variant round-trips.
        let alias = Origin::Alias(AliasInfo {
            runtime: RuntimeId::Tezos,
            native_address: b"tz1...".to_vec(),
        });
        set_origin_at(&mut host, &path, &alias).unwrap();
        assert_eq!(get_origin_at(&host, &path).unwrap(), Some(alias));
    }

    #[test]
    fn origin_for_implicit_roundtrip() {
        use crate::account::{
            get_origin_for_implicit, get_tezos_account_info, set_origin_for_implicit,
            set_tezos_account_info, TezosAccountInfo,
        };
        use tezos_crypto_rs::public_key_hash::PublicKeyHash;
        use tezos_evm_runtime::runtime::MockKernelHost;
        use tezosx_interfaces::Origin;

        let mut host = MockKernelHost::default();
        let pkh =
            PublicKeyHash::from_b58check("tz1KqTpEZ7Yob7QbPE4Hy4Wo8fHG8LhKxZSx").unwrap();

        // An account that has not been touched has no origin and no info.
        assert!(get_origin_for_implicit(&host, &pkh).unwrap().is_none());

        // A write to the origin path must leave the info path empty.
        set_origin_for_implicit(&mut host, &pkh, &Origin::Native).unwrap();
        assert_eq!(
            get_origin_for_implicit(&host, &pkh).unwrap(),
            Some(Origin::Native)
        );
        assert!(get_tezos_account_info(&host, &pkh).unwrap().is_none());

        // A write to the info path must leave the origin path untouched.
        let info = TezosAccountInfo {
            balance: U256::from(1),
            nonce: 2,
            pub_key: None,
        };
        set_tezos_account_info(&mut host, &pkh, info.clone()).unwrap();
        assert_eq!(get_tezos_account_info(&host, &pkh).unwrap(), Some(info));
        assert_eq!(
            get_origin_for_implicit(&host, &pkh).unwrap(),
            Some(Origin::Native)
        );
    }

    #[test]
    fn metered_balance_round_trip_matches_unmetered() {
        // Regression: the unmetered `balance` / `set_balance` overrides
        // on `tezosx-tezos-runtime::TezosImplicitAccount` read and
        // write the `TezosAccountInfo` RLP blob at `/info`, but the
        // `*_metered` defaults inherited from `TezlinkAccount` use the
        // separate-path layout (`<account>/balance`) — so a metered
        // credit lands at a dead path and is silently lost.
        use crate::account::{get_tezos_account_info, TezosImplicitAccount};
        use tezos_crypto_rs::public_key_hash::PublicKeyHash;
        use tezos_data_encoding::types::Narith;
        use tezos_evm_runtime::runtime::MockKernelHost;
        use tezos_execution::account_storage::TezlinkAccount;
        use tezos_execution::TezlinkOperationGas;

        let mut host = MockKernelHost::default();
        let pkh =
            PublicKeyHash::from_b58check("tz1KqTpEZ7Yob7QbPE4Hy4Wo8fHG8LhKxZSx").unwrap();
        let path = crate::account::path_to_tezos_account(&pkh).unwrap();
        let account = TezosImplicitAccount {
            pkh: pkh.clone(),
            path,
        };

        // Seed an initial balance via the unmetered path (which writes
        // the RLP blob at `/info`).
        let initial: Narith = 100u64.into();
        account.set_balance(&mut host, &initial).unwrap();

        // The metered read must observe the same balance as the
        // unmetered one. Without the override, it reads `/info/balance`
        // (empty) and returns 0.
        let mut gas = TezlinkOperationGas::start_milligas(1_000_000).unwrap();
        let metered = account.balance_metered(&mut gas, &host).unwrap();
        assert_eq!(
            metered, initial,
            "metered read disagrees with unmetered: {metered:?} vs {initial:?}"
        );

        // Credit via the metered path, then read back via the
        // unmetered one. The credited amount must persist in the RLP
        // blob at `/info`.
        let credited: Narith = 250u64.into();
        account
            .set_balance_metered(&mut gas, &mut host, &credited)
            .unwrap();
        let after = account.balance(&host).unwrap();
        assert_eq!(
            after, credited,
            "metered write lost: unmetered read sees {after:?}, expected {credited:?}"
        );

        // And the RLP blob's balance field reflects the credit.
        let info = get_tezos_account_info(&host, &pkh).unwrap().unwrap();
        assert_eq!(crate::account::u256_to_narith(&info.balance), credited);
    }

    #[test]
    fn set_manager_public_key_marks_native_on_first_reveal() {
        use crate::account::{get_origin_for_implicit, TezosImplicitAccount};
        use tezos_crypto_rs::{public_key::PublicKey, public_key_hash::PublicKeyHash};
        use tezos_evm_runtime::runtime::MockKernelHost;
        use tezos_execution::account_storage::TezosImplicitAccount as TezosImplicitAccountTrait;
        use tezosx_interfaces::Origin;

        let mut host = MockKernelHost::default();
        let pkh =
            PublicKeyHash::from_b58check("tz1KqTpEZ7Yob7QbPE4Hy4Wo8fHG8LhKxZSx").unwrap();
        let public_key = PublicKey::from_b58check(
            "edpkuBknW28nW72KG6RoHtYW7p12T6GKc7nAbwYX5m8Wd9sDVC9yav",
        )
        .unwrap();
        let path = crate::account::path_to_tezos_account(&pkh).unwrap();
        let account = TezosImplicitAccount {
            pkh: pkh.clone(),
            path,
        };

        // Before reveal, no classification.
        assert!(get_origin_for_implicit(&host, &pkh).unwrap().is_none());

        account
            .set_manager_public_key(&mut host, &public_key)
            .unwrap();

        // After reveal the classification is Native.
        assert_eq!(
            get_origin_for_implicit(&host, &pkh).unwrap(),
            Some(Origin::Native)
        );
    }
}
