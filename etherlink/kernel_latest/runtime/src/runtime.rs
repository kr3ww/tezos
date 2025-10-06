// SPDX-FileCopyrightText: 2023 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2023 Functori <contact@functori.com>
// SPDX-FileCopyrightText: 2023 Trilitech <contact@trili.tech>
// SPDX-FileCopyrightText: 2023 Marigold <contact@marigold.dev>
//
// SPDX-License-Identifier: MIT

// The kernel runtime requires both the standard Runtime and the
// new Extended one.

use std::{
    borrow::{Borrow, BorrowMut},
    collections::HashMap,
    marker::PhantomData,
};

use crate::{
    extensions::WithGas,
    internal_runtime::{ExtendedRuntime, InternalRuntime},
    mock_internal::MockInternal,
};
use rlp::{Decodable, Encodable, Rlp};
use tezos_evm_logging::{tracing::instrument, Level, Verbosity};
use tezos_smart_rollup_core::PREIMAGE_HASH_SIZE;
use tezos_smart_rollup_encoding::smart_rollup::SmartRollupAddress;
use tezos_smart_rollup_host::{
    dal_parameters::RollupDalParameters,
    input::Message,
    metadata::RollupMetadata,
    path::{OwnedPath, Path, RefPath},
    runtime::{Runtime as SdkRuntime, RuntimeError, ValueType},
};
use tezos_smart_rollup_mock::MockHost;

// Set by the node, contains the verbosity for the logs
pub const VERBOSITY_PATH: RefPath = RefPath::assert_from(b"/evm/logging_verbosity");

pub const WORLD_STATE_CHANGES_PATH: RefPath =
    RefPath::assert_from(b"/evm/world_state/changes/in_progress");

pub trait Runtime:
    SdkRuntime + InternalRuntime + ExtendedRuntime + Verbosity + WithGas
{
}

// If a type implements the Runtime, InternalRuntime and ExtendedRuntime traits,
// it also implements the kernel Runtime.
impl<T: SdkRuntime + InternalRuntime + ExtendedRuntime + Verbosity + WithGas> Runtime
    for T
{
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ValueUpdate {
    Set(Vec<u8>),
    Deleted,
}

impl Encodable for ValueUpdate {
    fn rlp_append(&self, s: &mut rlp::RlpStream) {
        match self {
            ValueUpdate::Set(data) => {
                s.begin_list(2);
                s.append(&0u8); // Tag for Set
                s.append(data);
            }
            ValueUpdate::Deleted => {
                s.begin_list(1);
                s.append(&1u8); // Tag for Deleted
            }
        }
    }
}

impl Decodable for ValueUpdate {
    fn decode(rlp: &Rlp) -> Result<Self, rlp::DecoderError> {
        let list_size = rlp.item_count()?;
        if list_size == 0 {
            return Err(rlp::DecoderError::RlpExpectedToBeList);
        }
        let tag: u8 = rlp.val_at(0)?;
        match tag {
            0 => {
                if list_size != 2 {
                    return Err(rlp::DecoderError::RlpIncorrectListLen);
                }
                let data: Vec<u8> = rlp.val_at(1)?;
                Ok(ValueUpdate::Set(data))
            }
            1 => {
                if list_size != 1 {
                    return Err(rlp::DecoderError::RlpIncorrectListLen);
                }
                Ok(ValueUpdate::Deleted)
            }
            _ => Err(rlp::DecoderError::Custom("Unknown tag for ValueUpdate")),
        }
    }
}

// This type has two interesting parts:
// 1. Host: BorrowMut<R> + Borrow<R>
//
//    This allows building a KernelHost that can own its host (see
//    KernelHost::default()) as long as this host can be borrowed. It makes it
//    compatible with type `KernelHost<&mut Host, _>`, which is the type built
//    in the kernel as the entrypoint only gives a mutable reference to the
//    host. As such, the implementation of the *Runtime traits work for both.
//
// 2. _pd: PhantomData<R>
//
//    SdkRuntime cannot be used directly as parameter of Borrow and BorrowMut as
//    it is a trait, it needs to be a parameter itself of the type.
//    However it is never used in the type itself, which will be rejected by the
//    compiler. PhantomData associates `R` to the struct with no cost at
//    runtime.
pub struct KernelHost<R: SdkRuntime, Host: BorrowMut<R> + Borrow<R>, Internal> {
    pub host: Host,
    pub internal: Internal,
    pub logs_verbosity: Level,
    pub execution_gas_used: u64,
    pub uncommitted_changes: HashMap<Vec<u8>, ValueUpdate>,
    pub _pd: PhantomData<R>,
}

impl<R: SdkRuntime, Host: BorrowMut<R> + Borrow<R>, Internal: InternalRuntime> SdkRuntime
    for KernelHost<R, Host, Internal>
{
    #[inline(always)]
    fn write_output(&mut self, from: &[u8]) -> Result<(), RuntimeError> {
        self.host.borrow_mut().write_output(from)
    }

    #[inline(always)]
    fn write_debug(&self, msg: &str) {
        self.host.borrow().write_debug(msg)
    }

    #[inline(always)]
    fn read_input(&mut self) -> Result<Option<Message>, RuntimeError> {
        self.host.borrow_mut().read_input()
    }

    #[instrument(skip(self), fields(res))]
    #[inline(always)]
    fn store_has<T: Path>(&self, path: &T) -> Result<Option<ValueType>, RuntimeError> {
        let res = match self.uncommitted_changes.get(path.as_bytes()) {
            Some(ValueUpdate::Set(_)) => {
                return Ok(Some(ValueType::ValueWithSubtree));
            }
            Some(ValueUpdate::Deleted) => {
                return Ok(None);
            }
            None => self.host.borrow().store_has(path)?,
        };

        #[cfg(feature = "tracing")]
        tracing::Span::current().record("res", res.is_some());

        Ok(res)
    }

    #[instrument(skip(self))]
    #[inline(always)]
    fn store_read<T: Path>(
        &self,
        path: &T,
        from_offset: usize,
        max_bytes: usize,
    ) -> Result<Vec<u8>, RuntimeError> {
        match self.uncommitted_changes.get(path.as_bytes()) {
            Some(ValueUpdate::Set(data)) => {
                let data_len = data.len();
                if from_offset >= data_len {
                    return Ok(vec![]);
                }
                let end = std::cmp::min(data_len, from_offset + max_bytes);
                return Ok(data[from_offset..end].to_vec());
            }
            Some(ValueUpdate::Deleted) => Err(RuntimeError::PathNotFound),
            None => self.host.borrow().store_read(path, from_offset, max_bytes),
        }
    }

    #[instrument(skip(self, buffer, from_offset))]
    #[inline(always)]
    fn store_read_slice<T: Path>(
        &self,
        path: &T,
        from_offset: usize,
        buffer: &mut [u8],
    ) -> Result<usize, RuntimeError> {
        match self.uncommitted_changes.get(path.as_bytes()) {
            Some(ValueUpdate::Set(data)) => {
                let data_len = data.len();
                if from_offset >= data_len {
                    return Ok(0);
                }
                let end = std::cmp::min(data_len, from_offset + buffer.len());
                let slice = &data[from_offset..end];
                buffer[..slice.len()].copy_from_slice(slice);
                return Ok(slice.len());
            }
            Some(ValueUpdate::Deleted) => Err(RuntimeError::PathNotFound),
            None => self
                .host
                .borrow()
                .store_read_slice(path, from_offset, buffer),
        }
    }

    #[instrument(skip(self), fields(size), err)]
    #[inline(always)]
    fn store_read_all(&self, path: &impl Path) -> Result<Vec<u8>, RuntimeError> {
        let res = match self.uncommitted_changes.get(path.as_bytes()) {
            Some(ValueUpdate::Set(data)) => data.clone(),
            Some(ValueUpdate::Deleted) => Err(RuntimeError::PathNotFound)?,
            None => self.host.borrow().store_read_all(path)?,
        };

        #[cfg(feature = "tracing")]
        tracing::Span::current().record("size", res.len());

        Ok(res)
    }

    #[instrument(skip(self, src))]
    #[inline(always)]
    fn store_write<T: Path>(
        &mut self,
        path: &T,
        src: &[u8],
        at_offset: usize,
    ) -> Result<(), RuntimeError> {
        let existing_value = match self.uncommitted_changes.get_mut(path.as_bytes()) {
            Some(ValueUpdate::Set(data)) => Some(data),
            _ => None,
        };
        if let Some(data) = existing_value {
            let required_len = at_offset + src.len();
            if data.len() < required_len {
                data.resize(required_len, 0);
            }
            data[at_offset..at_offset + src.len()].copy_from_slice(src);
        } else {
            let mut value = Vec::new();
            value.resize(at_offset + src.len(), 0);
            value[at_offset..at_offset + src.len()].copy_from_slice(src);
            self.uncommitted_changes
                .insert(path.as_bytes().to_vec(), ValueUpdate::Set(value));
        }
        Ok(())
    }

    #[instrument(skip(self, src), fields(size))]
    #[inline(always)]
    fn store_write_all<T: Path>(
        &mut self,
        path: &T,
        src: &[u8],
    ) -> Result<(), RuntimeError> {
        #[cfg(feature = "tracing")]
        tracing::Span::current().record("size", src.len());

        match self.uncommitted_changes.get_mut(path.as_bytes()) {
            Some(ValueUpdate::Set(data)) => {
                data.clear();
                data.extend_from_slice(src);
            }
            Some(ValueUpdate::Deleted) | None => {
                self.uncommitted_changes
                    .insert(path.as_bytes().to_vec(), ValueUpdate::Set(src.to_vec()));
            }
        }
        Ok(())
    }

    #[instrument(skip(self))]
    #[inline(always)]
    fn store_delete<T: Path>(&mut self, path: &T) -> Result<(), RuntimeError> {
        self.host.borrow_mut().store_delete(path)
    }

    #[instrument(skip(self))]
    #[inline(always)]
    fn store_delete_value<T: Path>(&mut self, path: &T) -> Result<(), RuntimeError> {
        match self.uncommitted_changes.get(path.as_bytes()) {
            Some(ValueUpdate::Set(_)) | None => {
                self.uncommitted_changes
                    .insert(path.as_bytes().to_vec(), ValueUpdate::Deleted);
                return Ok(());
            }
            Some(ValueUpdate::Deleted) => Ok(()),
        }
    }

    #[instrument(skip(self))]
    #[inline(always)]
    fn store_count_subkeys<T: Path>(&self, prefix: &T) -> Result<u64, RuntimeError> {
        self.host.borrow().store_count_subkeys(prefix)
    }

    #[instrument(skip(self))]
    #[inline(always)]
    fn store_move(
        &mut self,
        from_path: &impl Path,
        to_path: &impl Path,
    ) -> Result<(), RuntimeError> {
        self.host.borrow_mut().store_move(from_path, to_path)
    }

    #[instrument(skip(self))]
    #[inline(always)]
    fn store_copy(
        &mut self,
        from_path: &impl Path,
        to_path: &impl Path,
    ) -> Result<(), RuntimeError> {
        self.host.borrow_mut().store_copy(from_path, to_path)
    }

    #[inline(always)]
    fn reveal_preimage(
        &self,
        hash: &[u8; PREIMAGE_HASH_SIZE],
        destination: &mut [u8],
    ) -> Result<usize, RuntimeError> {
        self.host.borrow().reveal_preimage(hash, destination)
    }

    #[instrument(skip(self))]
    #[inline(always)]
    fn store_value_size(&self, path: &impl Path) -> Result<usize, RuntimeError> {
        self.host.borrow().store_value_size(path)
    }

    #[inline(always)]
    fn mark_for_reboot(&mut self) -> Result<(), RuntimeError> {
        self.host.borrow_mut().mark_for_reboot()
    }

    #[inline(always)]
    fn reveal_metadata(&self) -> RollupMetadata {
        self.host.borrow().reveal_metadata()
    }

    #[inline(always)]
    fn reveal_dal_page(
        &self,
        published_level: i32,
        slot_index: u8,
        page_index: i16,
        destination: &mut [u8],
    ) -> Result<usize, RuntimeError> {
        self.host.borrow().reveal_dal_page(
            published_level,
            slot_index,
            page_index,
            destination,
        )
    }

    #[inline(always)]
    fn reveal_dal_parameters(&self) -> RollupDalParameters {
        self.host.borrow().reveal_dal_parameters()
    }

    #[inline(always)]
    fn last_run_aborted(&self) -> Result<bool, RuntimeError> {
        // This function is never used by the kernel. Be aware that if you need to use it, you also
        // need to modify the WASM Runtime.
        unimplemented!()
    }

    #[inline(always)]
    fn upgrade_failed(&self) -> Result<bool, RuntimeError> {
        // This function is never used by the kernel. Be aware that if you need to use it, you also
        // need to modify the WASM Runtime.
        unimplemented!()
    }

    #[inline(always)]
    fn restart_forced(&self) -> Result<bool, RuntimeError> {
        // This function is never used by the kernel. Be aware that if you need to use it, you also
        // need to modify the WASM Runtime.
        unimplemented!()
    }

    #[inline(always)]
    fn reboot_left(&self) -> Result<u32, RuntimeError> {
        self.host.borrow().reboot_left()
    }

    #[inline(always)]
    fn runtime_version(&self) -> Result<String, RuntimeError> {
        // This function is never used by the kernel. Be aware that if you need to use it, you also
        // need to modify the WASM Runtime.
        unimplemented!()
    }
}

impl<R: SdkRuntime, Host: Borrow<R> + BorrowMut<R>, Internal: InternalRuntime>
    InternalRuntime for KernelHost<R, Host, Internal>
{
    #[inline(always)]
    fn __internal_store_get_hash<T: Path>(
        &mut self,
        path: &T,
    ) -> Result<Vec<u8>, RuntimeError> {
        self.internal.__internal_store_get_hash(path)
    }
}

impl<R: SdkRuntime, Host: BorrowMut<R> + Borrow<R>, Internal: InternalRuntime>
    ExtendedRuntime for KernelHost<R, Host, Internal>
{
    #[inline(always)]
    fn store_get_hash<T: Path>(&mut self, path: &T) -> Result<Vec<u8>, RuntimeError> {
        self.__internal_store_get_hash(path)
    }

    fn internal_store_read_all<T: Path>(
        &self,
        path: &T,
    ) -> Result<Vec<u8>, RuntimeError> {
        self.host.borrow().store_read_all(path)
    }

    fn commit(&mut self) -> Result<(), RuntimeError> {
        for (path, data) in self.uncommitted_changes.drain() {
            // Safety: we control the bytes stored as keys in uncommitted_changes
            let path = unsafe { OwnedPath::from_bytes_unchecked(path) };
            match data {
                ValueUpdate::Deleted => {
                    self.host.borrow_mut().store_delete_value(&path)?
                }
                ValueUpdate::Set(data) => {
                    self.host.borrow_mut().store_write_all(&path, &data)?
                }
            }
        }
        Ok(())
    }

    fn dump_uncommitted_store(&mut self) -> Result<(), RuntimeError> {
        let mut rlp = rlp::RlpStream::new();
        rlp.begin_list(self.uncommitted_changes.len());
        for (key, value) in &self.uncommitted_changes {
            rlp.begin_list(2);
            rlp.append(key);
            rlp.append(value);
        }
        let encoded = rlp.out().to_vec();
        self.host
            .borrow_mut()
            .store_write_all(&WORLD_STATE_CHANGES_PATH, &encoded)
    }

    fn read_uncommitted_store(&mut self) -> Result<(), RuntimeError> {
        let data = self
            .host
            .borrow()
            .store_read_all(&WORLD_STATE_CHANGES_PATH)?;
        let rlp = Rlp::new(&data);
        let list_size = rlp.item_count().map_err(|_| RuntimeError::DecodingError)?;
        let mut changes = HashMap::with_capacity(list_size);
        for i in 0..list_size {
            let entry = rlp.at(i).map_err(|_| RuntimeError::DecodingError)?;
            let key: Vec<u8> =
                entry.val_at(0).map_err(|_| RuntimeError::DecodingError)?;
            let value: ValueUpdate =
                entry.val_at(1).map_err(|_| RuntimeError::DecodingError)?;
            changes.insert(key, value);
        }
        self.uncommitted_changes.clear();
        self.uncommitted_changes.extend(changes);
        Ok(())
    }

    fn revert(&mut self) -> Result<(), RuntimeError> {
        self.uncommitted_changes.clear();
        Ok(())
    }
}

impl<R: SdkRuntime, Host: Borrow<R> + BorrowMut<R>, Internal>
    KernelHost<R, Host, Internal>
where
    for<'a> &'a mut Host: BorrowMut<R>,
{
    pub fn to_ref_host(&mut self) -> KernelHost<R, &mut Host, &mut Internal> {
        KernelHost {
            host: &mut self.host,
            internal: &mut self.internal,
            logs_verbosity: self.logs_verbosity,
            execution_gas_used: self.execution_gas_used,
            uncommitted_changes: self.uncommitted_changes.clone(),
            _pd: PhantomData,
        }
    }
}

impl<R: SdkRuntime, Host: BorrowMut<R> + Borrow<R>, Internal: InternalRuntime> Verbosity
    for KernelHost<R, Host, Internal>
{
    fn verbosity(&self) -> Level {
        self.logs_verbosity
    }
}

pub fn read_logs_verbosity<Host: tezos_smart_rollup_host::runtime::Runtime>(
    host: &Host,
) -> Level {
    match host.store_read(&VERBOSITY_PATH, 0, 1) {
        Ok(value) if value.len() == 1 => {
            Level::try_from(value[0]).unwrap_or(Level::default())
        }
        _ => Level::default(),
    }
}

impl<R: SdkRuntime, Host: BorrowMut<R> + Borrow<R>, Internal: InternalRuntime> WithGas
    for KernelHost<R, Host, Internal>
{
    fn add_execution_gas(&mut self, gas: u64) {
        self.execution_gas_used += gas;
    }

    fn executed_gas(&self) -> u64 {
        self.execution_gas_used
    }
}

impl<R: SdkRuntime, Host: BorrowMut<R> + Borrow<R>, I: InternalRuntime>
    KernelHost<R, Host, I>
{
    pub fn init(host: Host, internal: I) -> Self {
        let logs_verbosity = read_logs_verbosity(host.borrow());
        Self {
            host,
            internal,
            logs_verbosity,
            execution_gas_used: 0,
            uncommitted_changes: HashMap::new(),
            _pd: PhantomData,
        }
    }
}
pub type MockKernelHost = KernelHost<MockHost, MockHost, MockInternal>;

impl Default for MockKernelHost {
    fn default() -> Self {
        Self {
            host: MockHost::default(),
            internal: MockInternal(),
            logs_verbosity: Level::default(),
            execution_gas_used: 0,
            uncommitted_changes: HashMap::new(),
            _pd: PhantomData,
        }
    }
}

impl MockKernelHost {
    pub fn with_address(address: SmartRollupAddress) -> Self {
        let host = MockHost::with_address(&address);
        let internal = MockInternal();
        KernelHost {
            host,
            internal,
            logs_verbosity: Level::default(),
            execution_gas_used: 0,
            uncommitted_changes: HashMap::new(),
            _pd: PhantomData,
        }
    }
}
