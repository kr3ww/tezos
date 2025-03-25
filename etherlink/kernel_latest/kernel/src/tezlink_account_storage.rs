// SPDX-FileCopyrightText: 2022-2023 TriliTech <contact@trili.tech>
// SPDX-FileCopyrightText: 2023 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! Tezos account state and storage

use evm_execution::DurableStorageError;
use primitive_types::U256;
use tezos_data_encoding::enc::BinWriter;
use tezos_evm_runtime::runtime::Runtime;
use tezos_smart_rollup::types::PublicKeyHash;
use tezos_smart_rollup_host::path::{concat, OwnedPath, RefPath};
use tezos_storage::{read_u256_le_default, read_u64_le_default, write_u256_le};

use crate::tezlink_context;

#[derive(Debug, PartialEq)]
pub struct TezlinkImplicitAccount {
    path: OwnedPath,
}

// Implement this From trait to initialize the storage
impl From<OwnedPath> for TezlinkImplicitAccount {
    fn from(path: OwnedPath) -> Self {
        Self { path }
    }
}

const BALANCE_PATH: RefPath = RefPath::assert_from(b"/balance");

// The next paths are specific to implicit account and will not be used for contracts
const COUNTER_PATH: RefPath = RefPath::assert_from(b"/counter");

#[allow(dead_code)]
const CONSENSUS_KEY_PATH: RefPath = RefPath::assert_from(b"/consensus_key");

#[allow(dead_code)]
const DELEGATE_PATH: RefPath = RefPath::assert_from(b"/delegate");

#[allow(dead_code)]
const DELEGATE_DESACTIVATION_PATH: RefPath =
    RefPath::assert_from(b"/delegate_desactivation");

#[allow(dead_code)]
const DELEGATED_PATH: RefPath = RefPath::assert_from(b"/delegated");

#[allow(dead_code)]
const MANAGER_PATH: RefPath = RefPath::assert_from(b"/manager");

// In tezos context, PublicKeyHash are 22 bytes long
//      - one byte to know if its a KT1 or a tz
//      - 21 bytes for the public_key_hash
// This is true for KT1, tz1, tz2, tz3, tz4
fn account_path(
    originated: bool,
    pkh: &PublicKeyHash,
) -> Result<OwnedPath, DurableStorageError> {
    // Encode the public key hash using bin_write
    // to keep the tag of the public key hash
    let mut pkh_encoded: Vec<u8> = vec![originated as u8];
    pkh.bin_write(&mut pkh_encoded).map_err(|_| {
        DurableStorageError::RuntimeError(
            tezos_smart_rollup::host::RuntimeError::DecodingError,
        )
    })?;

    let path_string = alloc::format!("/{}", hex::encode(&pkh_encoded));
    OwnedPath::try_from(path_string).map_err(DurableStorageError::from)
}

impl TezlinkImplicitAccount {
    // We must provide the context object to get the full path in the durable storage
    #[allow(dead_code)]
    pub fn from_pkh(
        context: &tezlink_context::Context,
        originated: bool,
        pkh: &PublicKeyHash,
    ) -> Result<Self, DurableStorageError> {
        let path = concat(&context.contracts_index()?, &account_path(originated, pkh)?)?;
        Ok(path.into())
    }

    /// Get the **counter** for the Tezlink account. Default value is zero, so an account will
    /// _always_ have this **counter**.
    #[allow(dead_code)]
    pub fn counter(
        &self,
        host: &impl Runtime,
    ) -> Result<u64, tezos_storage::error::Error> {
        let path = concat(&self.path, &COUNTER_PATH)?;
        read_u64_le_default(host, &path, 0u64)
    }

    /// Get the **balance** of an account in Mutez held by the account.
    #[allow(dead_code)]
    pub fn balance(
        &self,
        host: &impl Runtime,
    ) -> Result<U256, tezos_storage::error::Error> {
        let path = concat(&self.path, &BALANCE_PATH)?;
        read_u256_le_default(host, &path, U256::zero())
    }

    /// Set the **balance** of an account in Mutez held by the account.
    #[allow(dead_code)]
    pub fn set_balance(
        &mut self,
        host: &mut impl Runtime,
        balance: U256,
    ) -> Result<(), tezos_storage::error::Error> {
        let path = concat(&self.path, &BALANCE_PATH)?;
        write_u256_le(host, &path, balance)
    }
}

#[cfg(test)]
mod test {
    use super::*;
    use std::str::FromStr;
    use tezos_evm_runtime::runtime::MockKernelHost;
    use tezos_smart_rollup::host::Runtime;

    #[test]
    fn test_read_balance() {
        let mut host = MockKernelHost::default();

        let balance = U256::from_str("2944").unwrap();

        // Set the balance in a hard coded way
        // octez-codec decode alpha.contract from '000002298c03ed7d454a101eb7022bc95f7e5f41ac78'
        // Result: "tz1KqTpEZ7Yob7QbPE4Hy4Wo8fHG8LhKxZSx"
        let path = RefPath::assert_from(b"/tezlink/context/contracts/index/000002298c03ed7d454a101eb7022bc95f7e5f41ac78/balance");
        let mut balance_array: [u8; 32] = [0; 32];
        balance.to_little_endian(&mut balance_array);
        host.store_write_all(&path, &balance_array).unwrap();

        // Initalize path for Tezlink context at /tezlink/context
        let context = tezlink_context::Context::init_context();

        // Public key hash in b58 for 000002298c03ed7d454a101eb7022bc95f7e5f41ac78
        let pkh = PublicKeyHash::from_b58check("tz1KqTpEZ7Yob7QbPE4Hy4Wo8fHG8LhKxZSx")
            .expect("Public key hash conversion should succeed");

        let account = TezlinkImplicitAccount::from_pkh(&context, false, &pkh)
            .expect("Can't create account");

        let read_balance = account.balance(&host).expect("Can't read balance");

        assert_eq!(balance, read_balance);
    }

    #[test]
    fn test_read_counter() {
        let mut host = MockKernelHost::default();

        let counter = 3u64;

        // Set the counter in a hard coded way
        // octez-codec decode alpha.contract from '000002298c03ed7d454a101eb7022bc95f7e5f41ac78'
        // Result: "tz1KqTpEZ7Yob7QbPE4Hy4Wo8fHG8LhKxZSx"
        let path = RefPath::assert_from(b"/tezlink/context/contracts/index/000002298c03ed7d454a101eb7022bc95f7e5f41ac78/counter");
        let counter_array: [u8; 8] = counter.to_le_bytes();
        host.store_write_all(&path, &counter_array).unwrap();

        // Initalize path for Tezlink context at /tezlink/context
        let context = tezlink_context::Context::init_context();

        // Public key hash in b58 for 0002298c03ed7d454a101eb7022bc95f7e5f41ac78
        let pkh = PublicKeyHash::from_b58check("tz1KqTpEZ7Yob7QbPE4Hy4Wo8fHG8LhKxZSx")
            .expect("Public key hash conversion should succeed");

        let account = TezlinkImplicitAccount::from_pkh(&context, false, &pkh)
            .expect("Can't create account");

        let read_counter = account.counter(&host).expect("Can't read counter");

        assert_eq!(counter, read_counter);
    }
}
