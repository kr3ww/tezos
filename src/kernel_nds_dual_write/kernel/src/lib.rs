// SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! Test kernel that writes the same keys to the two durable storages of the
//! WASM PVM.
//!
//! Every external inbox message is a command: a word, then for keyed
//! commands a space and the key, then for writes a space and the value. The
//! value continues to the end of the message. Keys are durable paths such
//! as `/dual/k1`. The kernel uses each key unchanged in the Irmin durable
//! storage (`store_*` host functions) and in database 0 of the new durable
//! storage (NDS, `nds_*` host functions).
//!
//! | Command       | Payload   | Effect                                                       |
//! |---------------|-----------|--------------------------------------------------------------|
//! | `signal`      |           | emit the `nds_host_functions` canonical-rollup signal        |
//! | `activate`    |           | originate the NDS: write `/kernel/env/activate_nds`          |
//! | `write`       | key value | write the value under the key in both storages               |
//! | `write-nds`   | key value | write the value under the key in the NDS only                |
//! | `write-irmin` | key value | write the value under the key in the Irmin storage only      |
//! | `check`       | key       | check that both storages hold the same bytes under the key   |
//! | `delete`      | key       | delete the key from both storages, and check that it is gone |
//! | `nds-hash`    |           | copy the NDS database hash to `/dual/nds_db_hash`            |
//!
//! After each command, the kernel records the outcome in the Irmin durable
//! storage, which a rollup node exposes over RPC. `/dual/result` holds `ok`,
//! `mismatch`, `error` or `unknown`. `/dual/error` holds the description of
//! the error or mismatch, and is absent on success.
//!
//! The NDS host functions exist only in the WASM PVM. On any other target
//! (native unit tests) the NDS commands fail with `Unsupported`.

use tezos_smart_rollup::entrypoint;
use tezos_smart_rollup_debug::debug_msg;
use tezos_smart_rollup_host::path::{OwnedPath, RefPath};
use tezos_smart_rollup_host::runtime::RuntimeError;
use tezos_smart_rollup_host::storage::StorageV1;
use tezos_smart_rollup_host::wasm::WasmHost;

const RESULT_PATH: RefPath = RefPath::assert_from(b"/dual/result");
const ERROR_PATH: RefPath = RefPath::assert_from(b"/dual/error");
const NDS_DB_HASH_PATH: RefPath = RefPath::assert_from(b"/dual/nds_db_hash");

/// A value at this path asks the PVM to create the NDS at the end of the
/// current `kernel_run`, if NDS is activated on chain.
const ACTIVATE_NDS_PATH: RefPath = RefPath::assert_from(b"/kernel/env/activate_nds");

/// `Canonical_rollup_signal "nds_host_functions"` in the outbox message
/// encoding of the protocol: union tag `3`, then the signal name with its
/// big-endian 32-bit length as prefix.
pub const NDS_SIGNAL_OUTBOX_MESSAGE: &[u8] = b"\x03\x00\x00\x00\x12nds_host_functions";

const EXTERNAL_MESSAGE_TAG: u8 = 1;

#[derive(Debug, PartialEq, Eq)]
enum Command<'a> {
    Signal,
    Activate,
    Write { key: &'a [u8], value: &'a [u8] },
    WriteNds { key: &'a [u8], value: &'a [u8] },
    WriteIrmin { key: &'a [u8], value: &'a [u8] },
    Check { key: &'a [u8] },
    Delete { key: &'a [u8] },
    NdsHash,
}

/// The word before the first space of `payload`, and everything after it.
fn split_word(payload: &[u8]) -> (&[u8], &[u8]) {
    match payload.iter().position(|&byte| byte == b' ') {
        Some(space) => (&payload[..space], &payload[space + 1..]),
        None => (payload, &[]),
    }
}

impl<'a> Command<'a> {
    fn parse(payload: &'a [u8]) -> Option<Self> {
        let (command, rest) = split_word(payload);
        let (key, value) = split_word(rest);
        let keyed = || (!key.is_empty()).then_some((key, value));
        let key_only = || (!key.is_empty() && value.is_empty()).then_some(key);
        let command = match command {
            b"signal" if rest.is_empty() => Self::Signal,
            b"activate" if rest.is_empty() => Self::Activate,
            b"nds-hash" if rest.is_empty() => Self::NdsHash,
            b"write" => {
                let (key, value) = keyed()?;
                Self::Write { key, value }
            }
            b"write-nds" => {
                let (key, value) = keyed()?;
                Self::WriteNds { key, value }
            }
            b"write-irmin" => {
                let (key, value) = keyed()?;
                Self::WriteIrmin { key, value }
            }
            b"check" => Self::Check { key: key_only()? },
            b"delete" => Self::Delete { key: key_only()? },
            _ => return None,
        };
        Some(command)
    }
}

enum Failure {
    /// The two storages disagree.
    Mismatch(String),
    /// A host function or a conversion failed.
    Host(String),
    /// The message is not a command the kernel knows.
    Unknown,
}

impl From<RuntimeError> for Failure {
    fn from(err: RuntimeError) -> Self {
        Self::Host(format!("{err:?}"))
    }
}

fn irmin_path(key: &[u8]) -> Result<OwnedPath, Failure> {
    OwnedPath::try_from(key.to_vec())
        .map_err(|err| Failure::Host(format!("invalid durable path: {err:?}")))
}

#[cfg(pvm_kind = "wasm")]
mod nds {
    use core::mem::MaybeUninit;

    use tezos_smart_rollup_host::storage::v2::{
        Key, NdsError, RegistryResizeRequest, WasmNds, WasmNdsHandle,
    };

    use super::Failure;

    /// The single NDS database the kernel uses.
    const DATABASE: usize = 0;

    /// Largest payload a single NDS host call accepts.
    const MAX_CHUNK: usize = 2048;

    impl From<NdsError> for Failure {
        fn from(err: NdsError) -> Self {
            Self::Host(format!("{err:?}"))
        }
    }

    fn key(bytes: &[u8]) -> Result<&Key, Failure> {
        Key::new(bytes).ok_or_else(|| Failure::Host("key too long for the NDS".to_string()))
    }

    /// The registry of a new NDS is empty: resize it to one database before
    /// the first access.
    fn ensure_database() -> Result<(), Failure> {
        let nds = WasmNdsHandle;
        if nds.is_empty()? {
            nds.resize(RegistryResizeRequest::Increment)?;
        }
        Ok(())
    }

    /// Replace the value under `key_bytes`, in chunks of the host-call size.
    /// Delete the key first, so that no tail of a longer previous value stays.
    pub fn set(key_bytes: &[u8], value: &[u8]) -> Result<(), Failure> {
        ensure_database()?;
        let nds = WasmNdsHandle;
        let key = key(key_bytes)?;
        nds.store_delete(DATABASE, key)?;
        for (index, chunk) in value.chunks(MAX_CHUNK).enumerate() {
            nds.store_write(DATABASE, key, index * MAX_CHUNK, chunk)?;
        }
        if value.is_empty() {
            nds.store_set(DATABASE, key, value)?;
        }
        Ok(())
    }

    pub fn exists(key_bytes: &[u8]) -> Result<bool, Failure> {
        Ok(WasmNdsHandle.store_exists(DATABASE, key(key_bytes)?)?)
    }

    pub fn value_size(key_bytes: &[u8]) -> Result<usize, Failure> {
        Ok(WasmNdsHandle.store_value_size(DATABASE, key(key_bytes)?)?)
    }

    pub fn read(key_bytes: &[u8]) -> Result<Vec<u8>, Failure> {
        let nds = WasmNdsHandle;
        let key = key(key_bytes)?;
        let size = nds.store_value_size(DATABASE, key)?;
        let mut value = Vec::with_capacity(size);
        let mut chunk = [MaybeUninit::<u8>::uninit(); MAX_CHUNK];
        while value.len() < size {
            let wanted = (size - value.len()).min(MAX_CHUNK);
            let read = nds.store_read(DATABASE, key, value.len(), &mut chunk[..wanted])?;
            if read == 0 {
                return Err(Failure::Host(
                    "nds_store_read returned no bytes".to_string(),
                ));
            }
            // SAFETY: the host initialised the first `read` bytes of `chunk`.
            value.extend(
                chunk[..read]
                    .iter()
                    .map(|byte| unsafe { byte.assume_init() }),
            );
        }
        Ok(value)
    }

    pub fn delete(key_bytes: &[u8]) -> Result<(), Failure> {
        WasmNdsHandle.store_delete(DATABASE, key(key_bytes)?)?;
        Ok(())
    }

    pub fn hash() -> Result<Vec<u8>, Failure> {
        Ok(WasmNdsHandle.hash_db(DATABASE)?.to_vec())
    }
}

#[cfg(not(pvm_kind = "wasm"))]
mod nds {
    use super::Failure;

    fn unsupported<T>() -> Result<T, Failure> {
        Err(Failure::Host("Unsupported".to_string()))
    }

    pub fn set(_key: &[u8], _value: &[u8]) -> Result<(), Failure> {
        unsupported()
    }

    pub fn exists(_key: &[u8]) -> Result<bool, Failure> {
        unsupported()
    }

    pub fn value_size(_key: &[u8]) -> Result<usize, Failure> {
        unsupported()
    }

    pub fn read(_key: &[u8]) -> Result<Vec<u8>, Failure> {
        unsupported()
    }

    pub fn delete(_key: &[u8]) -> Result<(), Failure> {
        unsupported()
    }

    pub fn hash() -> Result<Vec<u8>, Failure> {
        unsupported()
    }
}

fn run<Host: StorageV1 + WasmHost>(host: &mut Host, command: Command) -> Result<(), Failure> {
    match command {
        Command::Signal => host.write_output(NDS_SIGNAL_OUTBOX_MESSAGE)?,
        Command::Activate => host.store_write(&ACTIVATE_NDS_PATH, &[0], 0)?,
        Command::Write { key, value } => {
            host.store_write_all(&irmin_path(key)?, value)?;
            nds::set(key, value)?;
        }
        Command::WriteNds { key, value } => nds::set(key, value)?,
        Command::WriteIrmin { key, value } => host.store_write_all(&irmin_path(key)?, value)?,
        Command::Check { key } => {
            let path = irmin_path(key)?;
            let irmin_size = host.store_value_size(&path)?;
            let nds_size = nds::value_size(key)?;
            if irmin_size != nds_size {
                return Err(Failure::Mismatch(format!(
                    "value sizes differ: irmin {irmin_size}, nds {nds_size}"
                )));
            }
            if host.store_read_all(&path)? != nds::read(key)? {
                return Err(Failure::Mismatch("values differ".to_string()));
            }
        }
        Command::Delete { key } => {
            let path = irmin_path(key)?;
            host.store_delete(&path)?;
            nds::delete(key)?;
            let in_irmin = host.store_has(&path)?.is_some();
            let in_nds = nds::exists(key)?;
            if in_irmin || in_nds {
                return Err(Failure::Mismatch(format!(
                    "still present after delete: irmin {in_irmin}, nds {in_nds}"
                )));
            }
        }
        Command::NdsHash => host.store_write_all(&NDS_DB_HASH_PATH, &nds::hash()?)?,
    }
    Ok(())
}

/// Publish the outcome of the command word `command` under `/dual/result`
/// and `/dual/error`.
fn record<Host: StorageV1>(host: &mut Host, command: &[u8], outcome: Result<(), Failure>) {
    let (result, detail) = match outcome {
        Ok(()) => ("ok", None),
        Err(Failure::Mismatch(detail)) => ("mismatch", Some(detail)),
        Err(Failure::Host(detail)) => ("error", Some(detail)),
        Err(Failure::Unknown) => ("unknown", Some("unknown command".to_string())),
    };
    debug_msg!(
        "nds_dual_write: {} -> {} {}\n",
        String::from_utf8_lossy(command),
        result,
        detail.as_deref().unwrap_or("")
    );
    if let Err(err) = host.store_write_all(&RESULT_PATH, result.as_bytes()) {
        debug_msg!("nds_dual_write: cannot record the result: {err:?}\n");
    }
    let recorded = match detail {
        Some(detail) => host.store_write_all(&ERROR_PATH, detail.as_bytes()),
        None => host.store_delete_value(&ERROR_PATH),
    };
    if let Err(err) = recorded {
        debug_msg!("nds_dual_write: cannot record the error: {err:?}\n");
    }
}

#[entrypoint::main]
pub fn entry<Host: StorageV1 + WasmHost>(host: &mut Host) {
    while let Ok(Some(message)) = host.read_input() {
        let Some((&EXTERNAL_MESSAGE_TAG, payload)) = message.as_ref().split_first() else {
            continue;
        };
        let outcome = match Command::parse(payload) {
            Some(command) => run(host, command),
            None => Err(Failure::Unknown),
        };
        record(host, split_word(payload).0, outcome);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_bare_commands() {
        assert_eq!(Command::parse(b"signal"), Some(Command::Signal));
        assert_eq!(Command::parse(b"activate"), Some(Command::Activate));
        assert_eq!(Command::parse(b"nds-hash"), Some(Command::NdsHash));
    }

    #[test]
    fn parses_keyed_commands() {
        assert_eq!(
            Command::parse(b"write /dual/k1 some value"),
            Some(Command::Write {
                key: b"/dual/k1",
                value: b"some value"
            })
        );
        assert_eq!(
            Command::parse(b"write-nds /dual/k1"),
            Some(Command::WriteNds {
                key: b"/dual/k1",
                value: b""
            })
        );
        assert_eq!(
            Command::parse(b"write-irmin /dual/k1 v"),
            Some(Command::WriteIrmin {
                key: b"/dual/k1",
                value: b"v"
            })
        );
        assert_eq!(
            Command::parse(b"check /dual/k1"),
            Some(Command::Check { key: b"/dual/k1" })
        );
        assert_eq!(
            Command::parse(b"delete /dual/k1"),
            Some(Command::Delete { key: b"/dual/k1" })
        );
    }

    #[test]
    fn rejects_malformed_commands() {
        assert_eq!(Command::parse(b""), None);
        assert_eq!(Command::parse(b"bogus"), None);
        assert_eq!(Command::parse(b"write"), None);
        assert_eq!(Command::parse(b"write "), None);
        assert_eq!(Command::parse(b"check /dual/k1 extra"), None);
        assert_eq!(Command::parse(b"signal now"), None);
    }

    #[test]
    fn signal_message_is_the_protocol_encoding() {
        let payload = b"nds_host_functions";
        let mut expected = vec![3, 0, 0, 0, payload.len() as u8];
        expected.extend_from_slice(payload);
        assert_eq!(NDS_SIGNAL_OUTBOX_MESSAGE, expected.as_slice());
    }
}
