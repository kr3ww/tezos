// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use tezos_crypto_rs::hash::{ContractKt1Hash, HashTrait};
use tezos_smart_rollup_keyspace::KeySpace;

use crate::storage::world_state_handler::{KT1_B58_SIZE, NATIVE_TOKEN_TICKETER_KEY};

pub mod block;
pub mod code;
pub mod sequencer_key_change;
pub mod version;
pub mod world_state_handler;

pub fn read_ticketer(evm_world_state: &impl KeySpace) -> Option<ContractKt1Hash> {
    let buffer: [u8; KT1_B58_SIZE] =
        evm_world_state.get_prefix_exact(&NATIVE_TOKEN_TICKETER_KEY)?;
    let kt1_b58 = std::str::from_utf8(&buffer).ok()?;
    ContractKt1Hash::from_b58check(kt1_b58).ok()
}

#[cfg(test)]
mod tests {
    use tezos_evm_runtime::runtime_keyspaces::RuntimeKeyspaces;
    use tezos_smart_rollup_host::path::RefPath;
    use tezos_smart_rollup_host::storage::StorageV1;

    use super::*;

    const TICKETER: &str = "KT1DWVsu4Jtu2ficZ1qtNheGPunm5YVniegT";

    // The ticketer goes through the `/evm/world_state` keyspace. This proves
    // the keyspace reader picks up what the historical absolute path holds.
    #[test]
    fn the_ticketer_resolves_to_its_absolute_path() {
        let mut rk = RuntimeKeyspaces::default();

        assert_eq!(read_ticketer(rk.evm_world_state()), None);

        rk.host_mut()
            .store_write_all(
                &RefPath::assert_from(b"/evm/world_state/ticketer"),
                TICKETER.as_bytes(),
            )
            .unwrap();

        assert_eq!(
            read_ticketer(rk.evm_world_state()),
            Some(ContractKt1Hash::from_b58check(TICKETER).unwrap())
        );
    }

    // Bytes that are not a KT1 address read as absent rather than panicking.
    #[test]
    fn a_malformed_ticketer_reads_as_absent() {
        let mut rk = RuntimeKeyspaces::default();

        rk.host_mut()
            .store_write_all(
                &RefPath::assert_from(b"/evm/world_state/ticketer"),
                &[0xffu8; 36],
            )
            .unwrap();

        assert_eq!(read_ticketer(rk.evm_world_state()), None);
    }
}
