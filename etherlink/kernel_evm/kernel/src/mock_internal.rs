// SPDX-FileCopyrightText: 2023 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use crate::internal_storage::InternalRuntime;
use sha3::{Digest, Keccak256};
use tezos_smart_rollup_host::path::Path;
use tezos_smart_rollup_host::Error;
use tezos_smart_rollup_host::runtime::RuntimeError;
pub struct MockInternal();
impl InternalRuntime for MockInternal {
    fn __internal_store_get_hash<T: Path>(
        &mut self,
        path: &T,
    ) -> Result<Vec<u8>, RuntimeError> {
        Err(RuntimeError::HostErr(Error::StoreInvalidKey))
            /*
        let hash: [u8; 32] = Keccak256::digest(path.as_bytes()).into();
        Ok(hash.into())
        */
    }
}
