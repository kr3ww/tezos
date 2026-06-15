// SPDX-FileCopyrightText: 2022-2023 TriliTech <contact@trili.tech>
// SPDX-FileCopyrightText: 2023, 2025-2026 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! Ethereum code storage

use revm::{
    primitives::{Bytes, B256},
    state::Bytecode,
};
use tezos_smart_rollup_host::path::{concat, OwnedPath, Path, RefPath};
use tezos_smart_rollup_keyspace::{Key, KeySpace, KeySpaceLoader};

use crate::error::EvmDbError;

use crate::{
    helpers::storage::{bytes_hash, ks_read_u64_le_default, ks_write_u64_le},
    precompiles::constants::{
        FA_BRIDGE_SOL_CONTRACT, INTERNAL_FORWARDER_SOL_CONTRACT, XTZ_BRIDGE_SOL_CONTRACT,
    },
    storage::world_state_handler::evm_eth_accounts_name,
};

/// `eth_codes` sub-tree relative to the `/evm/eth_accounts` keyspace name.
/// Resolved against the keyspace, this reproduces the legacy absolute
/// `/evm/eth_accounts/eth_codes` path.
const EVM_CODES_RELATIVE_PATH: RefPath = RefPath::assert_from(b"/eth_codes");

/// Path to the EVM bytecode.
const CODE_PATH: RefPath = RefPath::assert_from(b"/code");

/// Path to the number of accounts that use specific bytecodes.
const REFERENCE_PATH: RefPath = RefPath::assert_from(b"/ref_count");

fn code_hash_path(code_hash: &B256) -> Result<OwnedPath, EvmDbError> {
    let code_hash_path_string = format!("/{code_hash:x}");
    Ok(OwnedPath::try_from(code_hash_path_string)?)
}

#[derive(Debug)]
pub struct CodeStorage {
    /// `/eth_codes/<hash>` relative to the `/evm/eth_accounts` keyspace name.
    prefix: OwnedPath,
    hash: B256,
}

impl CodeStorage {
    pub fn new(code_hash: &B256) -> Result<Self, EvmDbError> {
        let code_hash_path = code_hash_path(code_hash)?;
        let prefix = concat(&EVM_CODES_RELATIVE_PATH, &code_hash_path)?;
        Ok(Self {
            prefix,
            hash: *code_hash,
        })
    }

    /// Build a relative [`Key`] from a field suffix appended to this code's
    /// prefix, resolved against the `/evm/eth_accounts` keyspace name.
    fn key(&self, suffix: &impl Path) -> Result<Key, EvmDbError> {
        let path = concat(&self.prefix, suffix)?;
        Ok(Key::from_bytes(path.as_bytes())?)
    }

    fn exists(&self, ks: &impl KeySpace) -> Result<bool, EvmDbError> {
        Ok(ks.contains(&self.key(&CODE_PATH)?))
    }

    fn get_ref_count(&self, ks: &impl KeySpace) -> Result<u64, EvmDbError> {
        Ok(ks_read_u64_le_default(ks, &self.key(&REFERENCE_PATH)?, 0))
    }

    fn set_ref_count(
        &self,
        ks: &mut impl KeySpace,
        number_ref: u64,
    ) -> Result<(), EvmDbError> {
        ks_write_u64_le(ks, &self.key(&REFERENCE_PATH)?, number_ref)
    }

    fn increment_code_usage(&self, ks: &mut impl KeySpace) -> Result<(), EvmDbError> {
        let number_reference = self.get_ref_count(ks)?;
        let number_reference = number_reference.saturating_add(1u64);
        self.set_ref_count(ks, number_reference)
    }

    pub fn add(
        loader: &mut impl KeySpaceLoader,
        bytecode: &[u8],
        code_hash: Option<B256>,
    ) -> Result<B256, EvmDbError> {
        let code_hash = code_hash.unwrap_or_else(|| bytes_hash(bytecode));
        let code = Self::new(&code_hash)?;
        let mut ks = loader.load_or_create(evm_eth_accounts_name())?;
        if !code.exists(&ks)? {
            ks.set(&code.key(&CODE_PATH)?, bytecode)?;
        };
        code.increment_code_usage(&mut ks)?;
        Ok(code_hash)
    }

    pub fn get_code(
        &self,
        loader: &mut impl KeySpaceLoader,
    ) -> Result<Option<Bytecode>, EvmDbError> {
        if let Some(code) = get_precompile_bytecode(&self.hash)? {
            return Ok(Some(code));
        }
        let code_key = self.key(&CODE_PATH)?;
        let ks = loader.load_or_create(evm_eth_accounts_name())?;
        match ks.get(&code_key) {
            Some(code_bytes) => Bytecode::new_raw_checked(Bytes::from(code_bytes))
                .map(Some)
                .map_err(|source| EvmDbError::InvalidBytecode {
                    hash: self.hash,
                    source,
                }),
            None => Ok(None),
        }
    }

    fn decrement_code_usage(&self, ks: &mut impl KeySpace) -> Result<u64, EvmDbError> {
        let mut number_reference = self.get_ref_count(ks)?;
        if number_reference != 0 {
            // Condition avoids an unnecessary write access
            number_reference = number_reference.saturating_sub(1u64);
            self.set_ref_count(ks, number_reference)?;
        }
        Ok(number_reference)
    }

    pub fn delete(
        loader: &mut impl KeySpaceLoader,
        code_hash: &B256,
    ) -> Result<(), EvmDbError> {
        let code = Self::new(code_hash)?;
        let mut ks = loader.load_or_create(evm_eth_accounts_name())?;
        if code.exists(&ks)? {
            let number_reference = code.decrement_code_usage(&mut ks)?;
            // This was the last smart contract using this code
            if number_reference == 0 {
                ks.delete(&code.key(&CODE_PATH)?);
                ks.delete(&code.key(&REFERENCE_PATH)?);
            };
        };
        Ok(())
    }
}

pub fn get_precompile_bytecode(code_hash: &B256) -> Result<Option<Bytecode>, EvmDbError> {
    if code_hash == &XTZ_BRIDGE_SOL_CONTRACT.code_hash {
        Ok(Some(Bytecode::new_legacy(Bytes::from_static(
            XTZ_BRIDGE_SOL_CONTRACT.code,
        ))))
    } else if code_hash == &FA_BRIDGE_SOL_CONTRACT.code_hash {
        Ok(Some(Bytecode::new_legacy(Bytes::from_static(
            FA_BRIDGE_SOL_CONTRACT.code,
        ))))
    } else if code_hash == &INTERNAL_FORWARDER_SOL_CONTRACT.code_hash {
        Ok(Some(Bytecode::new_legacy(Bytes::from_static(
            INTERNAL_FORWARDER_SOL_CONTRACT.code,
        ))))
    } else {
        Ok(None)
    }
}

#[cfg(test)]
mod test {
    use super::CodeStorage;
    use crate::storage::world_state_handler::evm_eth_accounts_name;

    use revm::{
        primitives::{Bytes, B256, KECCAK_EMPTY},
        state::Bytecode,
    };
    use tezos_evm_runtime::runtime::MockKernelHost;
    use tezos_smart_rollup_keyspace::KeySpaceLoader;

    /// Reference count for `code_hash`, read through the keyspace.
    fn read_ref_count(host: &mut MockKernelHost, code_hash: &B256) -> u64 {
        let code = CodeStorage::new(code_hash).unwrap();
        let ks = host.load_or_create(evm_eth_accounts_name()).unwrap();
        code.get_ref_count(&ks).unwrap()
    }

    /// Whether the code for `code_hash` exists, checked through the keyspace.
    fn code_exists(host: &mut MockKernelHost, code_hash: &B256) -> bool {
        let code = CodeStorage::new(code_hash).unwrap();
        let ks = host.load_or_create(evm_eth_accounts_name()).unwrap();
        code.exists(&ks).unwrap()
    }

    #[test]
    fn test_empty_contract_hash_matches_default() {
        let mut host = MockKernelHost::default();
        let empty_code: Vec<u8> = vec![];

        let found_code_hash = CodeStorage::add(&mut host, &empty_code, None)
            .expect("Could not create code storage");

        assert_eq!(found_code_hash, KECCAK_EMPTY);
    }

    #[test]
    fn test_get_code_matches_given() {
        let mut host = MockKernelHost::default();
        let code: Vec<u8> = (0..100).collect();
        let code_hash = CodeStorage::add(&mut host, &code, None)
            .expect("Could not create code storage");
        let code_storage =
            CodeStorage::new(&code_hash).expect("Could not create code storage");
        let found_code = code_storage
            .get_code(&mut host)
            .expect("Could not retrieve code")
            .expect("Code should exist");
        assert_eq!(
            found_code,
            Bytecode::new_raw_checked(Bytes::from(code))
                .expect("Bytecode should be decodable")
        );
    }

    #[test]
    fn test_code_ref_is_incremented() {
        let mut host = MockKernelHost::default();
        let code: Vec<u8> = (0..100).collect();
        let code_hash = CodeStorage::add(&mut host, &code, None)
            .expect("Could not create code storage");

        assert_eq!(read_ref_count(&mut host, &code_hash), 1u64);

        let second_code_hash = CodeStorage::add(&mut host, &code, None)
            .expect("Could not create code storage");

        assert_eq!(second_code_hash, code_hash);

        assert_eq!(read_ref_count(&mut host, &code_hash), 2u64);

        let () = CodeStorage::delete(&mut host, &code_hash)
            .expect("Could not delete code storage");

        assert_eq!(read_ref_count(&mut host, &code_hash), 1u64);
    }

    #[test]
    fn test_code_is_deleted() {
        let mut host = MockKernelHost::default();

        assert!(
            !code_exists(&mut host, &KECCAK_EMPTY),
            "code storage should not exist"
        );

        let code: Vec<u8> = vec![];
        let _code_hash = CodeStorage::add(&mut host, &code, None)
            .expect("Could not create code storage");

        assert!(
            code_exists(&mut host, &KECCAK_EMPTY),
            "code storage should exist"
        );

        let _code_hash = CodeStorage::add(&mut host, &code, None)
            .expect("Could not create code storage");

        assert!(
            code_exists(&mut host, &KECCAK_EMPTY),
            "code storage should exist"
        );

        let () = CodeStorage::delete(&mut host, &KECCAK_EMPTY)
            .expect("Could not delete code storage");

        assert!(
            code_exists(&mut host, &KECCAK_EMPTY),
            "code storage should exist"
        );

        let () = CodeStorage::delete(&mut host, &KECCAK_EMPTY)
            .expect("Could not delete code storage");

        assert!(
            !code_exists(&mut host, &KECCAK_EMPTY),
            "code storage should not exists"
        );
    }

    #[test]
    fn test_get_code_from_non_existing_code() {
        let mut host = MockKernelHost::default();

        let code: Vec<u8> = (0..100).collect();
        let code_hash = CodeStorage::add(&mut host, &code, None).unwrap();
        let code_storage = CodeStorage::new(&code_hash).unwrap();
        CodeStorage::delete(&mut host, &code_hash).unwrap();
        let empty_code = code_storage.get_code(&mut host).unwrap();

        assert_eq!(empty_code, None);
    }
}
