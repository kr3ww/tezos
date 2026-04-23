use revm::primitives::Address;
use tezos_smart_rollup_host::{
    path::{concat, OwnedPath, RefPath},
    storage::StorageV1,
};
use tezosx_interfaces::RuntimeId;

use evm_types::{DecodeError, InternalError};

// Path where accounts informations are stored.
const ACCOUNTS_PATH: RefPath = crate::storage::world_state_handler::EVM_ACCOUNTS_PATH;

pub fn store_alias(
    host: &mut impl StorageV1,
    native_address: &Address,
    runtime_id: RuntimeId,
    alias: &str,
) -> Result<(), InternalError> {
    let address_bytes = native_address.0;
    let path = OwnedPath::try_from(format!(
        "/aliases/{:x}/{:x}",
        address_bytes,
        <RuntimeId as Into<u8>>::into(runtime_id)
    ))?;
    host.store_write_all(&concat(&ACCOUNTS_PATH, &path)?, alias.as_bytes())?;
    Ok(())
}

pub fn get_alias(
    host: &impl StorageV1,
    native_address: &Address,
    runtime_id: RuntimeId,
) -> Result<Option<String>, InternalError> {
    let address_bytes = native_address.0;
    let path = OwnedPath::try_from(format!(
        "/aliases/{:x}/{:x}",
        address_bytes,
        <RuntimeId as Into<u8>>::into(runtime_id)
    ))?;
    match host.store_read_all(&concat(&ACCOUNTS_PATH, &path)?) {
        Ok(bytes) => Ok(Some(
            String::from_utf8(bytes).map_err(|e| DecodeError::Utf8(e.to_string()))?,
        )),
        Err(tezos_smart_rollup_host::runtime::RuntimeError::PathNotFound) => Ok(None),
        Err(e) => Err(e.into()),
    }
}
