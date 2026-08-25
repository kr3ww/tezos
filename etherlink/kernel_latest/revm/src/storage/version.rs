// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use revm::primitives::hardfork::SpecId;
use tezos_smart_rollup_keyspace::extensions::KeySpaceExtNum;
use tezos_smart_rollup_keyspace::{Key, KeySpace, KeySpaceWriteError};

// The EVM version is read and written through the `/evm/world_state` keyspace
// at this relative key.
const EVM_VERSION_KEY: Key = Key::from_static(b"/evm_version");

#[derive(Default, Clone, Copy)]
#[repr(u32)]
pub enum EVMVersion {
    Shanghai = 0,
    Cancun = 1,
    Prague = 2,
    #[default]
    Osaka = 3,
}

impl EVMVersion {
    pub fn to_le_bytes(&self) -> [u8; 4] {
        (*self as u32).to_le_bytes()
    }

    pub fn from_le_bytes(bytes: [u8; 4]) -> Self {
        match u32::from_le_bytes(bytes) {
            0 => EVMVersion::Shanghai,
            1 => EVMVersion::Cancun,
            2 => EVMVersion::Prague,
            3 => EVMVersion::Osaka,
            _ => EVMVersion::default(),
        }
    }
}

impl From<EVMVersion> for SpecId {
    fn from(evm_version: EVMVersion) -> Self {
        match evm_version {
            EVMVersion::Shanghai => SpecId::SHANGHAI,
            EVMVersion::Cancun => SpecId::CANCUN,
            EVMVersion::Prague => SpecId::PRAGUE,
            EVMVersion::Osaka => SpecId::OSAKA,
        }
    }
}

pub fn store_evm_version(
    evm_world_state: &mut impl KeySpace,
    evm_version: &EVMVersion,
) -> Result<(), KeySpaceWriteError> {
    evm_world_state.store_le(&EVM_VERSION_KEY, *evm_version as u32)
}

/// Reads the EVM version, falling back to the default and persisting it on
/// first use.
pub fn read_evm_version(evm_world_state: &mut impl KeySpace) -> EVMVersion {
    match evm_world_state.get_le::<4, u32>(&EVM_VERSION_KEY) {
        Some(evm_version) => EVMVersion::from_le_bytes(evm_version.to_le_bytes()),
        None => {
            let _ = store_evm_version(evm_world_state, &EVMVersion::default());
            EVMVersion::default()
        }
    }
}

#[cfg(test)]
mod tests {
    use tezos_evm_runtime::runtime_keyspaces::RuntimeKeyspaces;
    use tezos_smart_rollup_host::path::RefPath;
    use tezos_smart_rollup_host::storage::StorageV1;

    use super::{read_evm_version, store_evm_version, EVMVersion, SpecId};

    // The EVM version goes through the `/evm/world_state` keyspace. This
    // proves the keyspace writer lands at the historical absolute path and
    // round-trips through the keyspace reader.
    #[test]
    fn evm_version_resolves_to_absolute_path() {
        let mut rk = RuntimeKeyspaces::default();

        store_evm_version(rk.evm_world_state_mut(), &EVMVersion::Cancun).unwrap();

        assert_eq!(
            rk.host_mut()
                .store_read_all(&RefPath::assert_from(b"/evm/world_state/evm_version"))
                .unwrap(),
            EVMVersion::Cancun.to_le_bytes()
        );
        assert_eq!(
            SpecId::from(read_evm_version(rk.evm_world_state_mut())),
            SpecId::CANCUN
        );
    }

    // An absent version reads as the default, and the read persists it.
    #[test]
    fn an_absent_evm_version_is_stored_on_first_read() {
        let mut rk = RuntimeKeyspaces::default();

        assert_eq!(
            SpecId::from(read_evm_version(rk.evm_world_state_mut())),
            SpecId::from(EVMVersion::default())
        );
        assert_eq!(
            rk.host_mut()
                .store_read_all(&RefPath::assert_from(b"/evm/world_state/evm_version"))
                .unwrap(),
            EVMVersion::default().to_le_bytes()
        );
    }
}
