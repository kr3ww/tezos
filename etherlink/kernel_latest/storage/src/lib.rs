// SPDX-FileCopyrightText: 2023 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2023-2024 Functori <contact@functori.com>
// SPDX-FileCopyrightText: 2023 Marigold <contact@marigold.dev>
// SPDX-FileCopyrightText: 2024 Trilitech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

pub mod error;
pub mod helpers;

use crate::error::Error;

use helpers::is_incomplete;
use nom::error::ParseError;
use nom::Finish;
use primitive_types::{H256, U256};
use rlp::{Decodable, Encodable};

use tezos_crypto_rs::hash::{ContractKt1Hash, HashTrait};
use tezos_data_encoding::enc::BinWriter;
use tezos_data_encoding::nom as tezos_nom;
use tezos_data_encoding::nom::NomReader;
use tezos_ethereum::rlp_helpers::FromRlpBytes;
use tezos_nom::error::DecodeError;
use tezos_smart_rollup_host::path::*;
use tezos_smart_rollup_host::runtime::{RuntimeError, ValueType};
use tezos_smart_rollup_host::storage::StorageV1;
use tezos_smart_rollup_keyspace::{Key, KeySpace};

/// The size of one 256 bit word. Size in bytes.
pub const WORD_SIZE: usize = 32usize;

/// The size of contract hash encoded in base58.
pub const KT1_B58_SIZE: usize = 36usize;

/// Return up to buffer.len() from the given path in storage and
/// store the read slice in `buffer`.
///
/// NB: Value is read starting 0.
pub fn store_read_slice(
    host: &impl StorageV1,
    path: &impl Path,
    buffer: &mut [u8],
    expected_size: usize,
) -> Result<(), Error> {
    let size = host.store_read_slice(path, 0, buffer)?;
    if size == expected_size {
        Ok(())
    } else {
        Err(Error::InvalidLoadValue {
            expected: expected_size,
            actual: size,
        })
    }
}

/// Get the path corresponding to an index of H256.
pub fn path_from_h256(index: &H256) -> Result<OwnedPath, Error> {
    let path_string = format!("/{}", hex::encode(index.to_fixed_bytes()));
    OwnedPath::try_from(path_string).map_err(Error::from)
}

/// Return a 32 bytes hash from storage at the given `path`.
///
/// NB: The given bytes are interpreted in big endian order.
pub fn read_h256_be(host: &impl StorageV1, path: &impl Path) -> anyhow::Result<H256> {
    let mut buffer = [0_u8; WORD_SIZE];
    store_read_slice(host, path, &mut buffer, WORD_SIZE)?;
    Ok(H256::from_slice(&buffer))
}

/// Return a 32 bytes hash from storage at the given `path`.
///
/// NB: The given bytes are interpreted in big endian order.
pub fn read_h256_be_opt(
    host: &impl StorageV1,
    path: &impl Path,
) -> Result<Option<H256>, Error> {
    match host.store_read(path, 0, WORD_SIZE) {
        Ok(bytes) if bytes.len() == WORD_SIZE => Ok(Some(H256::from_slice(&bytes))),
        Ok(_) | Err(RuntimeError::PathNotFound) => Ok(None),
        Err(err) => Err(err.into()),
    }
}

/// Return a 32 bytes hash from storage at the given `path`.
/// If the path is not found, `default` is returned.
///
/// NB: The given bytes are interpreted in big endian order.
pub fn read_h256_be_default(
    host: &impl StorageV1,
    path: &impl Path,
    default: H256,
) -> Result<H256, Error> {
    match read_h256_be_opt(host, path)? {
        Some(v) => Ok(v),
        None => Ok(default),
    }
}

/// Write a 32 bytes hash into storage at the given `path`.
///
/// NB: The hash is stored in big endian order.
pub fn write_h256_be(
    host: &mut impl StorageV1,
    path: &impl Path,
    hash: H256,
) -> Result<(), Error> {
    Ok(host.store_write(path, hash.as_bytes(), 0)?)
}

/// Return an unsigned 32 bytes value from storage at the given `path`.
///
/// NB: The given bytes are interpreted in little endian order.
pub fn read_u256_le(host: &impl StorageV1, path: &impl Path) -> Result<U256, Error> {
    let bytes = host.store_read(path, 0, 32)?;
    Ok(U256::from_little_endian(&bytes))
}

/// Return an unsigned 32 bytes value from storage at the given `path`.
/// If the path is not found, `default` is returned.
///
/// NB: The given bytes are interpreted in little endian order.
pub fn read_u256_le_default(
    host: &impl StorageV1,
    path: &impl Path,
    default: U256,
) -> Result<U256, Error> {
    match host.store_read(path, 0, WORD_SIZE) {
        Ok(bytes) if bytes.len() == WORD_SIZE => Ok(U256::from_little_endian(&bytes)),
        Ok(_) | Err(RuntimeError::PathNotFound) => Ok(default),
        Err(err) => Err(err.into()),
    }
}

/// Write an unsigned 32 bytes value into storage at the given `path`.
///
/// NB: The value is stored in little endian order.
pub fn write_u256_le(
    host: &mut impl StorageV1,
    path: &impl Path,
    value: U256,
) -> Result<(), Error> {
    let mut bytes: [u8; WORD_SIZE] = value.into();
    value.to_little_endian(&mut bytes);
    host.store_write(path, &bytes, 0).map_err(Error::from)
}

/// Return an unsigned 8 bytes value from storage at the given `path`.
///
/// NB: The given bytes are interpreted in little endian order.
pub fn read_u64_le(host: &impl StorageV1, path: &impl Path) -> Result<u64, Error> {
    let mut bytes = [0; std::mem::size_of::<u64>()];
    host.store_read_slice(path, 0, bytes.as_mut_slice())?;
    Ok(u64::from_le_bytes(bytes))
}

/// Write an unsigned 8 bytes value into storage at the given `path`.
///
/// NB: The value is stored in little endian order.
pub fn write_u64_le(
    host: &mut impl StorageV1,
    path: &impl Path,
    value: u64,
) -> Result<(), Error> {
    host.store_write(path, value.to_le_bytes().as_slice(), 0)
        .map_err(Error::from)
}

/// Store `src` (which must be encodable) as rlp bytes into storage
/// at the given `path`.
pub fn store_rlp<T: Encodable>(
    src: &T,
    host: &mut impl StorageV1,
    path: &impl Path,
) -> Result<(), Error> {
    host.store_write_all(path, &src.rlp_bytes())
        .map_err(Error::from)
}

/// Return a decodable value from storage as rlp bytes
/// at the given `path`.
pub fn read_rlp<T: Decodable>(
    host: &impl StorageV1,
    path: &impl Path,
) -> Result<T, Error> {
    let bytes = host.store_read_all(path)?;
    FromRlpBytes::from_rlp_bytes(&bytes).map_err(Error::from)
}

/// Return a potential decodable value from storage as rlp bytes
/// at the given `path`.
///
/// If there is no data, `None` is returned.
pub fn read_optional_rlp<T: Decodable>(
    host: &impl StorageV1,
    path: &impl Path,
) -> Result<Option<T>, anyhow::Error> {
    if let Some(ValueType::Value) = host.store_has(path)? {
        let elt = read_rlp(host, path)?;
        Ok(Some(elt))
    } else {
        Ok(None)
    }
}

/// Return a base58 contract address from storage at the given `path`.
pub fn read_b58_kt1(host: &impl StorageV1, path: &impl Path) -> Option<ContractKt1Hash> {
    let bytes = host.store_read(path, 0, KT1_B58_SIZE).ok()?;
    let kt1_b58 = String::from_utf8(bytes).ok()?;
    ContractKt1Hash::from_b58check(&kt1_b58).ok()
}

/// Returns the base58 contract address at the given `key`, over the same
/// bytes as [`read_b58_kt1`] reads at the path the key resolves to.
pub fn get_b58_kt1(ks: &impl KeySpace, key: &Key) -> Option<ContractKt1Hash> {
    let buffer: [u8; KT1_B58_SIZE] = ks.get_prefix_exact(key)?;
    let kt1_b58 = std::str::from_utf8(&buffer).ok()?;
    ContractKt1Hash::from_b58check(kt1_b58).ok()
}

/// Store the `value` into the storage at the given `path`
///
/// The stored value must implement BinWriter
pub fn store_bin(
    value: &impl BinWriter,
    host: &mut impl StorageV1,
    path: &impl Path,
) -> Result<(), Error> {
    let mut buffer = vec![];
    value.bin_write(&mut buffer)?;
    host.store_write_all(path, &buffer)?;
    Ok(())
}

/// Decode a complete `NomReader` value out of `bytes`, rejecting both
/// incomplete parses and trailing data.
fn decode_nom_value<T: for<'a> NomReader<'a>>(bytes: &[u8]) -> Result<T, Error> {
    let result = T::nom_read(bytes);
    // The finish function may panic if the parser is a *streaming parser* that has not enough data.
    // To be sure we don't panic, verify if the result is complete
    if is_incomplete(&result) {
        let incomplete_error =
            DecodeError::from_error_kind(bytes, nom::error::ErrorKind::Eof);
        return Err(incomplete_error.into());
    }
    // Finish the parsing because we can't panic now
    let (remaining, value) = result.finish()?;
    // Verify that all data were consumed
    if !remaining.is_empty() {
        return Err(Error::NomReadError(format!(
            "decoding didn't consume all data, remaining data: {remaining:?}"
        )));
    }
    Ok(value)
}

/// Return a potential decoded value using NomReader
/// at the given `path`
pub fn read_nom_value<T: for<'a> NomReader<'a>>(
    host: &impl StorageV1,
    path: &impl Path,
) -> Result<T, Error> {
    let bytes = host.store_read_all(path)?;
    decode_nom_value(&bytes)
}

/// Return an optional decoded value using NomReader
/// at the given `path`
pub fn read_optional_nom_value<T: for<'a> NomReader<'a>>(
    host: &impl StorageV1,
    path: &impl Path,
) -> Result<Option<T>, Error> {
    // Read directly and map a missing path to `None`, avoiding the extra
    // `store_has` probe (same pattern as [`read_optional_nom_value_bounded`]).
    match host.store_read_all(path) {
        Ok(bytes) => decode_nom_value(&bytes).map(Some),
        Err(RuntimeError::PathNotFound) => Ok(None),
        Err(err) => Err(err.into()),
    }
}

/// Returns the value at the given `key`, or `None` when the key is absent,
/// reading at most `max_bytes`.
///
/// The keyspace counterpart of the bounded readers above, and the reason
/// the keyspace accessor [`read_nom`] does not serve here: reading the whole
/// value takes a second host call to learn its size, which this one saves.
///
/// `max_bytes` MUST be an upper bound on the encoded size of `T` at this key:
/// a shorter bound feeds the decoder a partial value, which errors rather than
/// returning a wrong one.
///
/// [`read_nom`]: tezos_smart_rollup_keyspace::extensions::KeySpaceExtBin::read_nom
pub fn get_nom_bounded<T: for<'a> NomReader<'a>>(
    ks: &impl KeySpace,
    key: &Key,
    max_bytes: usize,
) -> Result<Option<T>, Error> {
    Ok(get_nom_bounded_with_len(ks, key, max_bytes)?.map(|(value, _len)| value))
}

/// [`get_nom_bounded`], with the number of bytes the value took, for a caller
/// that charges the read by it and would otherwise encode the value again to
/// learn it.
pub fn get_nom_bounded_with_len<T: for<'a> NomReader<'a>>(
    ks: &impl KeySpace,
    key: &Key,
    max_bytes: usize,
) -> Result<Option<(T, usize)>, Error> {
    let mut buffer = vec![0; max_bytes];
    let Some(len) = ks.read(key, 0, &mut buffer) else {
        return Ok(None);
    };
    buffer.truncate(len);
    decode_nom_value(&buffer).map(|value| Some((value, len)))
}

#[cfg(test)]
mod tests {
    use super::*;
    use tezos_data_encoding::types::Narith;
    use tezos_evm_runtime::runtime::MockKernelHost;
    use tezos_smart_rollup_host::path::RefPath;
    use tezos_smart_rollup_keyspace::extensions::KeySpaceExtNum;
    use tezos_smart_rollup_keyspace::KeySpaceLoader;

    const PATH: RefPath = RefPath::assert_from(b"/some/value");

    /// A value read back through a generous bound matches what was
    /// written — the bound being larger than the value is the normal
    /// case and must not corrupt the read — and the length reported by
    /// the `_with_len` variant is the value's encoded size, not the
    /// bound.
    #[test]
    fn bounded_read_matches_written_value() {
        let mut host = MockKernelHost::default();
        let value: Narith = 123_456_u64.into();
        store_bin(&value, &mut host, &PATH).unwrap();
        let mut encoded = Vec::new();
        value.bin_write(&mut encoded).unwrap();

        let ks = host.load_or_create("/some".parse().unwrap()).unwrap();
        let read: Option<Narith> = get_nom_bounded(&ks, &key(b"/value"), 32).unwrap();
        assert_eq!(Some(value.clone()), read);

        let read_with_len = get_nom_bounded_with_len(&ks, &key(b"/value"), 32).unwrap();
        assert_eq!(Some((value, encoded.len())), read_with_len);
    }

    /// A missing key yields `Ok(None)` from both getters — one host read,
    /// no separate existence probe.
    #[test]
    fn bounded_read_missing_key() {
        let mut host = MockKernelHost::default();
        let ks = host.load_or_create("/some".parse().unwrap()).unwrap();

        let read: Option<Narith> = get_nom_bounded(&ks, &key(b"/value"), 32).unwrap();
        assert_eq!(None, read);

        let read_with_len: Option<(Narith, usize)> =
            get_nom_bounded_with_len(&ks, &key(b"/value"), 32).unwrap();
        assert_eq!(None, read_with_len);
    }

    /// A bound smaller than the encoded value truncates the read, so the
    /// decoder sees a partial value: it must fail loudly rather than
    /// return a wrong value. `128` encodes to two `Narith` bytes
    /// (`0x80 0x01`); reading a single byte leaves the continuation bit
    /// set with no follow-up byte.
    #[test]
    fn bounded_read_too_small_bound_fails() {
        let mut host = MockKernelHost::default();
        let value: Narith = 128_u64.into();
        store_bin(&value, &mut host, &PATH).unwrap();

        let ks = host.load_or_create("/some".parse().unwrap()).unwrap();
        let read: Result<Option<Narith>, _> = get_nom_bounded(&ks, &key(b"/value"), 1);
        assert!(read.is_err());

        let read_with_len: Result<Option<(Narith, usize)>, _> =
            get_nom_bounded_with_len(&ks, &key(b"/value"), 1);
        assert!(read_with_len.is_err());
    }

    const KT1: &str = "KT18amZmM5W7qDWVt2pH6uj7sCEd3kbzLrHT";

    fn key(bytes: &[u8]) -> Key {
        Key::from_bytes(bytes).unwrap()
    }

    // Each value written through the raw host at the absolute path must read
    // back identically through the keyspace helper at the relative key: the
    // helpers must not change the byte layout.

    #[test]
    fn u64_le_byte_compatible_with_absolute_helper() {
        let mut host = MockKernelHost::default();
        let path = RefPath::assert_from(b"/ks/number");
        host.store_write_all(&path, &42u64.to_le_bytes()).unwrap();

        let ks = host.load_or_create("/ks".parse().unwrap()).unwrap();
        assert_eq!(ks.get_le(&key(b"/number")), Some(42u64));
    }

    #[test]
    fn u64_le_missing_key_is_path_not_found() {
        let mut host = MockKernelHost::default();
        let ks = host.load_or_create("/ks".parse().unwrap()).unwrap();
        assert_eq!(ks.get_le::<8, u64>(&key(b"/missing")), None);
    }

    #[test]
    fn le_default_helpers_return_default_when_absent_and_value_when_present() {
        let mut host = MockKernelHost::default();
        {
            let ks = host.load_or_create("/ks".parse().unwrap()).unwrap();
            // Absent keys fall back to the supplied default.
            assert_eq!(ks.get_le_or(&key(b"/u64"), 7u64), 7);
            assert_eq!(ks.get_le_or(&key(b"/u32"), 7u32), 7);
            assert_eq!(ks.get_le_or(&key(b"/u16"), 7u16), 7);
        }
        host.store_write_all(&RefPath::assert_from(b"/ks/u64"), &9u64.to_le_bytes())
            .unwrap();
        host.store_write_all(&RefPath::assert_from(b"/ks/u32"), &9u32.to_le_bytes())
            .unwrap();
        host.store_write_all(&RefPath::assert_from(b"/ks/u16"), &9u16.to_le_bytes())
            .unwrap();
        let ks = host.load_or_create("/ks".parse().unwrap()).unwrap();
        assert_eq!(ks.get_le_or(&key(b"/u64"), 7u64), 9);
        assert_eq!(ks.get_le_or(&key(b"/u32"), 7u32), 9);
        assert_eq!(ks.get_le_or(&key(b"/u16"), 7u16), 9);
    }

    #[test]
    fn i64_le_round_trips() {
        let mut host = MockKernelHost::default();
        let path = RefPath::assert_from(b"/ks/number");
        host.store_write_all(&path, &(-42i64).to_le_bytes())
            .unwrap();

        let ks = host.load_or_create("/ks".parse().unwrap()).unwrap();
        assert_eq!(ks.get_le(&key(b"/number")), Some(-42i64));
    }

    #[test]
    fn be_reads_the_same_bytes_the_other_way_round() {
        let mut host = MockKernelHost::default();
        host.store_write_all(
            &RefPath::assert_from(b"/ks/number"),
            &0x0102_0304u32.to_be_bytes(),
        )
        .unwrap();

        let ks = host.load_or_create("/ks".parse().unwrap()).unwrap();
        assert_eq!(ks.get_be(&key(b"/number")), Some(0x0102_0304u32));
        // The same bytes read little-endian give the byte-swapped value, so
        // the two readers cannot be confused for one another.
        assert_eq!(ks.get_le(&key(b"/number")), Some(0x0403_0201u32));
        assert_eq!(ks.get_be_or(&key(b"/missing"), 7u32), 7);
    }

    #[test]
    fn b58_kt1_byte_compatible_with_absolute_helper() {
        let mut host = MockKernelHost::default();
        let path = RefPath::assert_from(b"/ks/contract");
        host.store_write_all(&path, KT1.as_bytes()).unwrap();

        assert_eq!(
            crate::read_b58_kt1(&host, &path),
            ContractKt1Hash::from_b58check(KT1).ok()
        );
        let ks = host.load_or_create("/ks".parse().unwrap()).unwrap();
        assert_eq!(
            get_b58_kt1(&ks, &key(b"/contract")),
            ContractKt1Hash::from_b58check(KT1).ok()
        );
    }

    #[test]
    fn b58_kt1_missing_or_garbage_is_none() {
        let mut host = MockKernelHost::default();
        let path = RefPath::assert_from(b"/ks/garbage");
        host.store_write_all(&path, b"not a contract").unwrap();

        let ks = host.load_or_create("/ks".parse().unwrap()).unwrap();
        assert_eq!(get_b58_kt1(&ks, &key(b"/garbage")), None);
        assert_eq!(get_b58_kt1(&ks, &key(b"/missing")), None);
    }

    // An integer written through the keyspace must land at the absolute path
    // the relative key resolves to, so a migrated value stays readable at its
    // historical durable location.

    #[test]
    fn written_integers_land_at_their_absolute_path_and_round_trip() {
        let mut host = MockKernelHost::default();
        {
            let mut ks = host.load_or_create("/ks".parse().unwrap()).unwrap();
            ks.store_le(&key(b"/level"), 7u32).unwrap();
            ks.store_le(&key(b"/nb_chunks"), 7u16).unwrap();
            ks.store_le(&key(b"/ts"), -42i64).unwrap();
        }
        assert_eq!(
            host.store_read_all(&RefPath::assert_from(b"/ks/level"))
                .unwrap(),
            7u32.to_le_bytes()
        );
        assert_eq!(
            host.store_read_all(&RefPath::assert_from(b"/ks/nb_chunks"))
                .unwrap(),
            7u16.to_le_bytes()
        );
        assert_eq!(
            host.store_read_all(&RefPath::assert_from(b"/ks/ts"))
                .unwrap(),
            (-42i64).to_le_bytes()
        );

        let ks = host.load_or_create("/ks".parse().unwrap()).unwrap();
        assert_eq!(ks.get_le(&key(b"/level")), Some(7u32));
        assert_eq!(ks.get_le(&key(b"/nb_chunks")), Some(7u16));
        assert_eq!(ks.get_le(&key(b"/ts")), Some(-42i64));
    }
}
