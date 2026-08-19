// SPDX-FileCopyrightText: 2022-2023 TriliTech <contact@trili.tech>
// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! Account addressing, construction, and origin classification helpers.

use crate::account_storage::{TezosImplicitAccount, TezosOriginatedAccount};
use mir::ast::{big_map::BigMapId, AddressHash};
use tezos_crypto_rs::hash::ContractKt1Hash;
use tezos_protocol::contract::Contract;
use tezos_smart_rollup::types::PublicKeyHash;
use tezos_smart_rollup_host::path::{concat, OwnedPath, Path, PathError, RefPath};
use tezos_smart_rollup_keyspace::{Key, KeyError, KeySpace};
use tezosx_interfaces::Origin;

/// Root of the Michelson account state.
///
/// Kept outside the SafeStorage mirror: the accounts keyspace carries its
/// own transaction over this root, and its frames back up the whole
/// prefix, big maps included.
pub const TEZOS_ACCOUNTS_ROOT: RefPath = RefPath::assert_from(b"/tez/tez_accounts");

// Account resolution helpers.

/// Resolve the implicit (`tz1`/`tz2`/`tz3`) account for a public key hash.
pub fn implicit_from_public_key_hash(
    pkh: &PublicKeyHash,
) -> Result<TezosImplicitAccount, tezos_storage::error::Error> {
    let key = crate::account_storage::key_to_tezos_account(pkh)
        .map_err(|e| tezos_storage::error::Error::TcError(e.to_string()))?;
    Ok(TezosImplicitAccount {
        pkh: pkh.clone(),
        key,
    })
}

/// Resolve the implicit account backing a [`Contract`]. Errors on an
/// originated (`KT1`) contract.
pub fn implicit_from_contract(
    contract: &Contract,
) -> Result<TezosImplicitAccount, tezos_storage::error::Error> {
    match contract {
        Contract::Implicit(pkh) => implicit_from_public_key_hash(pkh),
        _ => Err(tezos_storage::error::Error::OriginatedToImplicit),
    }
}

/// Resolve the originated (`KT1`) account under the Tezos accounts root.
pub fn originated_from_kt1(
    kt1: &ContractKt1Hash,
) -> Result<TezosOriginatedAccount, tezos_storage::error::Error> {
    let key = contracts::account_key(&Contract::Originated(kt1.clone()))?;
    Ok(TezosOriginatedAccount {
        kt1: kt1.clone(),
        key,
    })
}

/// Resolve the originated account backing a [`Contract`] under the Tezos
/// accounts root. Errors on an implicit contract.
pub fn originated_from_contract(
    contract: &Contract,
) -> Result<TezosOriginatedAccount, tezos_storage::error::Error> {
    match contract {
        Contract::Originated(kt1) => originated_from_kt1(kt1),
        _ => Err(tezos_storage::error::Error::ImplicitToOriginated),
    }
}

/// Read the origin classification (native / alias) for the given address.
pub fn read_origin_for_address(
    tez_accounts: &impl KeySpace,
    address: &AddressHash,
) -> Result<Option<Origin>, tezos_storage::error::Error> {
    match address {
        // A tz1/2/3 is a public-key hash: it is intrinsically Tezos-native
        // and can never be an alias (aliases are materialized as KT1
        // forwarders). Its classification is therefore [Origin::Native] by
        // construction, with no durable read and no stored `/origin` record.
        AddressHash::Implicit(_) => Ok(Some(Origin::Native)),
        AddressHash::Kt1(kt1) => {
            let originated = originated_from_kt1(kt1)?;
            originated.origin(tez_accounts)
        }
        AddressHash::Sr1(_) => Ok(None),
    }
}

pub mod contracts {
    use mir::ast::BinWriter;

    use super::*;

    const ROOT: RefPath = RefPath::assert_from(b"/contracts");

    const GLOBAL_COUNTER: RefPath = RefPath::assert_from(b"/global_counter");

    const BALANCE: Key = Key::from_static(b"/balance");

    /// The contract index, as a key of the accounts keyspace. Spelled out
    /// rather than composed from [ROOT] and [INDEX]: see
    /// `contracts_index_key_matches_the_path_builders`.
    const INDEX_KEY: Key = Key::from_static(b"/contracts/index");

    pub fn root() -> Result<OwnedPath, PathError> {
        concat(&TEZOS_ACCOUNTS_ROOT, &ROOT)
    }

    pub fn global_counter() -> Result<OwnedPath, PathError> {
        concat(&root()?, &GLOBAL_COUNTER)
    }

    /// Path segment identifying a contract under [`index`], using the same
    /// encoding as the octez node's context (see
    /// `octez-codec describe alpha.contract binary schema`).
    pub fn account_path(
        contract: &Contract,
    ) -> Result<OwnedPath, tezos_storage::error::Error> {
        let mut contract_encoded = Vec::new();
        contract
            .bin_write(&mut contract_encoded)
            .map_err(|_| tezos_smart_rollup::host::RuntimeError::DecodingError)?;

        let path_string = alloc::format!("/{}", hex::encode(&contract_encoded));
        Ok(OwnedPath::try_from(path_string)?)
    }

    /// Key of a contract's subtree in the accounts keyspace.
    pub fn account_key(contract: &Contract) -> Result<Key, tezos_storage::error::Error> {
        Ok(INDEX_KEY.concat(account_path(contract)?.as_bytes())?)
    }

    /// Key of an originated account's mutez balance. (Implicit accounts keep
    /// their balance in the RLP `/info` record.)
    pub fn balance_key(
        account: &TezosOriginatedAccount,
    ) -> Result<Key, tezos_storage::error::Error> {
        Ok(account.key.concat(&BALANCE)?)
    }
}

pub mod big_maps {
    use tezos_crypto_rs::hash::ScriptExprHash;

    use super::*;

    const BIG_MAP_PATH: RefPath = RefPath::assert_from(b"/big_map");

    /// The big-map subtree, as a live root of the SafeStorage mirror: a whole
    /// big map's copy or delete cannot be expressed in the flat KeySpace API,
    /// so those two speak raw [StorageV1] and the mirror routes the whole
    /// subtree to the live storage the accounts keyspace frames protect.
    /// Must stay equal to [root()]: see `big_maps_root_matches_the_builders`.
    pub const ROOT: RefPath = RefPath::assert_from(b"/tez/tez_accounts/big_map");

    const KEY_TYPE_PATH: RefPath = RefPath::assert_from(b"/key_type");

    const VALUE_TYPE_PATH: RefPath = RefPath::assert_from(b"/value_type");

    const NEXT_ID_PATH: RefPath = RefPath::assert_from(b"/next_id");

    const TOTAL_BYTES_PATH: RefPath = RefPath::assert_from(b"/total_bytes");

    pub(crate) fn root() -> Result<OwnedPath, PathError> {
        concat(&TEZOS_ACCOUNTS_ROOT, &BIG_MAP_PATH)
    }

    pub fn next_id_path() -> Result<OwnedPath, PathError> {
        concat(&root()?, &NEXT_ID_PATH)
    }

    pub fn big_map_path(id: &BigMapId) -> Result<OwnedPath, PathError> {
        concat(&root()?, &OwnedPath::try_from(format!("/{id}"))?)
    }

    pub fn key_type_path(id: &BigMapId) -> Result<OwnedPath, PathError> {
        concat(&big_map_path(id)?, &KEY_TYPE_PATH)
    }

    pub fn value_type_path(id: &BigMapId) -> Result<OwnedPath, PathError> {
        concat(&big_map_path(id)?, &VALUE_TYPE_PATH)
    }

    pub fn total_bytes_path(id: &BigMapId) -> Result<OwnedPath, PathError> {
        concat(&big_map_path(id)?, &TOTAL_BYTES_PATH)
    }

    pub fn value_path(
        id: &BigMapId,
        key_hashed: &ScriptExprHash,
    ) -> Result<OwnedPath, PathError> {
        let key_hex = hex::encode(key_hashed);
        concat(
            &big_map_path(id)?,
            &OwnedPath::try_from(format!("/{key_hex}"))?,
        )
    }
}

pub mod address_registry {
    use mir::ast::{AddressHash, ByteReprTrait};

    use super::*;

    /// The registry, as a key of the accounts keyspace.
    const ROOT: Key = Key::from_static(b"/address_registry");

    /// Key of an address's registry entry, relative to the accounts keyspace.
    pub fn entry_key(address: &AddressHash) -> Result<Key, KeyError> {
        let addr_hex = hex::encode(address.to_bytes_vec());
        ROOT.concat(format!("/{addr_hex}"))
    }

    /// Key of the registry counter. Constant, so it is spelled out: no
    /// allocation and no error to handle.
    pub const COUNTER_KEY: Key = Key::from_static(b"/address_registry/counter");
}

pub mod code {
    use super::*;

    const CODE: Key = Key::from_static(b"/data/code");

    const STORAGE: Key = Key::from_static(b"/data/storage");

    /// Classification record (`Origin`) of an originated account, read to
    /// resolve a code-less alias to the shared implementation. [origin_key] is
    /// the only way to reach it, so its reader and its writer share one
    /// spelling.
    const ORIGIN: Key = Key::from_static(b"/origin");

    /// Aggregated storage-accounting record: holds [code_size],
    /// [storage_size], [used_bytes] and [paid_bytes] in a single value, so
    /// they can be read and written with one host call. The code and storage
    /// *blobs* (`/data/code`, `/data/storage`) stay separate.
    const INFO: Key = Key::from_static(b"/info");

    /// Key of `segment` under an originated account, relative to the accounts
    /// keyspace.
    fn segment_key(
        account: &TezosOriginatedAccount,
        segment: &Key,
    ) -> Result<Key, tezos_storage::error::Error> {
        Ok(account.key.concat(segment)?)
    }

    pub fn info_key(
        account: &TezosOriginatedAccount,
    ) -> Result<Key, tezos_storage::error::Error> {
        segment_key(account, &INFO)
    }

    pub fn code_key(
        account: &TezosOriginatedAccount,
    ) -> Result<Key, tezos_storage::error::Error> {
        segment_key(account, &CODE)
    }

    pub fn storage_key(
        account: &TezosOriginatedAccount,
    ) -> Result<Key, tezos_storage::error::Error> {
        segment_key(account, &STORAGE)
    }

    pub fn origin_key(
        account: &TezosOriginatedAccount,
    ) -> Result<Key, tezos_storage::error::Error> {
        segment_key(account, &ORIGIN)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use mir::ast::{BinWriter, ByteReprTrait};
    use tezos_crypto_rs::blake2b;
    use tezos_evm_runtime::runtime_keyspaces::RuntimeKeyspaces;

    /// The durable path a key of the accounts keyspace resolves to: the
    /// keyspace prepends its own name to every key it is handed.
    fn durable(key: &Key) -> Vec<u8> {
        [TEZOS_ACCOUNTS_ROOT.as_bytes(), key.as_bytes()].concat()
    }

    /// Every key of the address registry resolves to the path the raw host
    /// used, so the cut-over moved no byte. The old paths are spelled out
    /// rather than rebuilt, so no shared builder can drift and hide a move.
    #[test]
    fn address_registry_keys_keep_their_durable_paths() {
        assert_eq!(
            durable(&address_registry::COUNTER_KEY),
            b"/tez/tez_accounts/address_registry/counter"
        );
        let zero = AddressHash::default();
        assert_eq!(
            durable(&address_registry::entry_key(&zero).unwrap()),
            format!(
                "/tez/tez_accounts/address_registry/{}",
                hex::encode(zero.to_bytes_vec())
            )
            .into_bytes()
        );
    }

    /// Same guarantee for the Michelson account state.
    #[test]
    fn account_keys_keep_their_durable_paths() {
        let contract =
            Contract::from_b58check("KT18amZmM5W7qDWVt2pH6uj7sCEd3kbzLrHT").unwrap();
        let account = originated_from_kt1(match &contract {
            Contract::Originated(kt1) => kt1,
            _ => unreachable!("KT1 parses as originated"),
        })
        .unwrap();
        let index = format!(
            "/tez/tez_accounts/contracts/index/{}",
            hex::encode({
                let mut bytes = Vec::new();
                contract.bin_write(&mut bytes).unwrap();
                bytes
            })
        );

        assert_eq!(
            durable(&contracts::account_key(&contract).unwrap()),
            index.clone().into_bytes()
        );
        for (key, segment) in [
            (contracts::balance_key(&account).unwrap(), "/balance"),
            (code::info_key(&account).unwrap(), "/info"),
            (code::code_key(&account).unwrap(), "/data/code"),
            (code::storage_key(&account).unwrap(), "/data/storage"),
            (code::origin_key(&account).unwrap(), "/origin"),
        ] {
            assert_eq!(durable(&key), format!("{index}{segment}").into_bytes());
        }
    }

    /// [big_maps::ROOT] is spelled out so it can name a live root of the
    /// mirror, while the path builders derive the same prefix by
    /// concatenation: the two must never drift apart.
    #[test]
    fn big_maps_root_matches_the_builders() {
        assert_eq!(big_maps::root().unwrap(), OwnedPath::from(&big_maps::ROOT));
    }

    #[test]
    fn read_origin_for_address_implicit_is_native_by_construction() {
        let rk = RuntimeKeyspaces::default();
        let pkh =
            PublicKeyHash::from_b58check("tz1KqTpEZ7Yob7QbPE4Hy4Wo8fHG8LhKxZSx").unwrap();
        let address = AddressHash::Implicit(pkh);

        // An implicit account is Native by construction: classification needs
        // no durable read and stores no `/origin` record.
        assert_eq!(
            read_origin_for_address(rk.tez_accounts(), &address).unwrap(),
            Some(Origin::Native),
        );
    }

    #[test]
    fn read_origin_for_address_kt1_round_trips_classification() {
        let mut rk = RuntimeKeyspaces::default();
        let kt1 = ContractKt1Hash::from(blake2b::digest_160(b"kt1-test-seed"));
        let address = AddressHash::Kt1(kt1.clone());

        // Unrecorded: returns None.
        assert!(read_origin_for_address(rk.tez_accounts(), &address)
            .unwrap()
            .is_none());

        // Native: returns Native.
        originated_from_kt1(&kt1)
            .unwrap()
            .set_origin(rk.tez_accounts_mut(), &Origin::Native)
            .unwrap();
        assert_eq!(
            read_origin_for_address(rk.tez_accounts(), &address).unwrap(),
            Some(Origin::Native),
        );
    }
}
