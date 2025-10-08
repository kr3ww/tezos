// SPDX-FileCopyrightText: 2023 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2023, 2025 Functori <contact@functori.com>
// SPDX-FileCopyrightText: 2023 Trilitech <contact@trili.tech>
// SPDX-FileCopyrightText: 2023 Marigold <contact@marigold.dev>
//
// SPDX-License-Identifier: MIT

// The kernel runtime requires both the standard Runtime and the
// new Extended one.

use std::{
    borrow::{Borrow, BorrowMut},
    marker::PhantomData,
};

use crate::{
    extensions::WithGas,
    internal_runtime::{ExtendedRuntime, InternalRuntime},
    mock_internal::MockInternal,
};
#[cfg(feature = "tracing")]
use core::fmt;
// use opentelemetry::trace::TracerProvider;
#[cfg(feature = "tracing")]
use opentelemetry_sdk::{
    error::{OTelSdkError, OTelSdkResult},
    trace::{/* SdkTracerProvider, */ SpanData, SpanExporter},
    Resource,
};
#[cfg(feature = "tracing")]
use std::sync::{
    atomic::{AtomicBool, Ordering}, // Once,
};
use tezos_evm_logging::{tracing::instrument, Level, Verbosity};
use tezos_smart_rollup_core::PREIMAGE_HASH_SIZE;
use tezos_smart_rollup_encoding::smart_rollup::SmartRollupAddress;
use tezos_smart_rollup_host::{
    dal_parameters::RollupDalParameters,
    input::Message,
    metadata::RollupMetadata,
    path::{Path, RefPath},
    runtime::{Runtime as SdkRuntime, RuntimeError, ValueType},
};
use tezos_smart_rollup_mock::MockHost;
// use tracing::subscriber::set_global_default;
// use tracing_opentelemetry::layer;
// use tracing_subscriber::prelude::__tracing_subscriber_SubscriberExt;
// use tracing_subscriber::Registry;

// Set by the node, contains the verbosity for the logs
pub const VERBOSITY_PATH: RefPath = RefPath::assert_from(b"/evm/logging_verbosity");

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
    #[cfg(feature = "tracing")]
    pub kernel_span_exporter: KernelSpanExporter,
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
        let res = self.host.borrow().store_has(path)?;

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
        self.host.borrow().store_read(path, from_offset, max_bytes)
    }

    #[instrument(skip(self, buffer, from_offset))]
    #[inline(always)]
    fn store_read_slice<T: Path>(
        &self,
        path: &T,
        from_offset: usize,
        buffer: &mut [u8],
    ) -> Result<usize, RuntimeError> {
        self.host
            .borrow()
            .store_read_slice(path, from_offset, buffer)
    }

    #[instrument(skip(self), fields(size), err)]
    #[inline(always)]
    fn store_read_all(&self, path: &impl Path) -> Result<Vec<u8>, RuntimeError> {
        let res = self.host.borrow().store_read_all(path)?;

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
        self.host.borrow_mut().store_write(path, src, at_offset)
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

        self.host.borrow_mut().store_write_all(path, src)
    }

    #[instrument(skip(self))]
    #[inline(always)]
    fn store_delete<T: Path>(&mut self, path: &T) -> Result<(), RuntimeError> {
        self.host.borrow_mut().store_delete(path)
    }

    #[instrument(skip(self))]
    #[inline(always)]
    fn store_delete_value<T: Path>(&mut self, path: &T) -> Result<(), RuntimeError> {
        self.host.borrow_mut().store_delete_value(path)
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
}

impl<R: SdkRuntime, Host: Borrow<R> + BorrowMut<R>, Internal>
    KernelHost<R, Host, Internal>
where
    for<'a> &'a mut Host: BorrowMut<R>,
{
    #[cfg(feature = "tracing")]
    pub fn to_ref_host(&mut self) -> KernelHost<R, &mut Host, &mut Internal> {
        KernelHost {
            host: &mut self.host,
            internal: &mut self.internal,
            logs_verbosity: self.logs_verbosity,
            execution_gas_used: self.execution_gas_used,
            // TODO: double check if the following line is ok
            kernel_span_exporter: KernelSpanExporter::new(),
            _pd: PhantomData,
        }
    }

    #[cfg(not(feature = "tracing"))]
    pub fn to_ref_host(&mut self) -> KernelHost<R, &mut Host, &mut Internal> {
        KernelHost {
            host: &mut self.host,
            internal: &mut self.internal,
            logs_verbosity: self.logs_verbosity,
            execution_gas_used: self.execution_gas_used,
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
    #[cfg(feature = "tracing")]
    pub fn init(host: Host, internal: I) -> Self {
        let logs_verbosity = read_logs_verbosity(host.borrow());
        Self {
            host,
            internal,
            logs_verbosity,
            execution_gas_used: 0,
            kernel_span_exporter: KernelSpanExporter::default(),
            _pd: PhantomData,
        }
    }

    #[cfg(not(feature = "tracing"))]
    pub fn init(host: Host, internal: I) -> Self {
        let logs_verbosity = read_logs_verbosity(host.borrow());
        Self {
            host,
            internal,
            logs_verbosity,
            execution_gas_used: 0,
            _pd: PhantomData,
        }
    }
}
pub type MockKernelHost = KernelHost<MockHost, MockHost, MockInternal>;

impl Default for MockKernelHost {
    #[cfg(feature = "tracing")]
    fn default() -> Self {
        Self {
            host: MockHost::default(),
            internal: MockInternal(),
            logs_verbosity: Level::default(),
            execution_gas_used: 0,
            kernel_span_exporter: KernelSpanExporter::default(),
            _pd: PhantomData,
        }
    }

    #[cfg(not(feature = "tracing"))]
    fn default() -> Self {
        Self {
            host: MockHost::default(),
            internal: MockInternal(),
            logs_verbosity: Level::default(),
            execution_gas_used: 0,
            _pd: PhantomData,
        }
    }
}

impl MockKernelHost {
    #[cfg(feature = "tracing")]
    pub fn with_address(address: SmartRollupAddress) -> Self {
        let host = MockHost::with_address(&address);
        let internal = MockInternal();
        KernelHost {
            host,
            internal,
            logs_verbosity: Level::default(),
            execution_gas_used: 0,
            kernel_span_exporter: KernelSpanExporter::default(),
            _pd: PhantomData,
        }
    }

    #[cfg(not(feature = "tracing"))]
    pub fn with_address(address: SmartRollupAddress) -> Self {
        let host = MockHost::with_address(&address);
        let internal = MockInternal();
        KernelHost {
            host,
            internal,
            logs_verbosity: Level::default(),
            execution_gas_used: 0,
            _pd: PhantomData,
        }
    }
}

#[cfg(feature = "tracing")]
pub struct KernelSpanExporter {
    resource: Resource,
    is_shutdown: AtomicBool,
    resource_emitted: AtomicBool,
}

#[cfg(feature = "tracing")]
impl KernelSpanExporter {
    pub fn new() -> Self {
        Self {
            resource: Resource::builder().build(),
            is_shutdown: AtomicBool::new(false),
            resource_emitted: AtomicBool::new(false),
        }
    }
}

#[cfg(feature = "tracing")]
impl Default for KernelSpanExporter {
    fn default() -> Self {
        Self::new()
    }
}

#[cfg(feature = "tracing")]
impl<R, Host, Internal> fmt::Debug for KernelHost<R, Host, Internal>
where
    R: SdkRuntime,
    Host: BorrowMut<R> + Borrow<R>,
{
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("KernelSpanExporter")
    }
}

#[cfg(feature = "tracing")]
fn format_spans(batch: Vec<SpanData>) -> String {
    let mut s = String::new();

    for span in batch.into_iter() {
        s += span.instrumentation_scope.name();
    }

    s
}

#[cfg(feature = "tracing")]
impl<R, Host, Internal> SpanExporter for KernelHost<R, Host, Internal>
where
    R: SdkRuntime + Sync + Send + 'static,
    Host: BorrowMut<R> + Borrow<R> + Sync + Send + 'static,
    Internal: Send + Sync + 'static,
{
    async fn export(&self, batch: Vec<SpanData>) -> OTelSdkResult {
        if self.kernel_span_exporter.is_shutdown.load(Ordering::SeqCst) {
            Err(OTelSdkError::AlreadyShutdown)
        } else {
            if self
                .kernel_span_exporter
                .resource_emitted
                .compare_exchange(false, true, Ordering::SeqCst, Ordering::SeqCst)
                .is_err()
            {
                self.host.borrow().write_debug(&format_spans(batch));
            } else {
                self.host.borrow().write_debug("else condition");
            }
            Ok(())
        }
    }

    fn shutdown(&mut self) -> OTelSdkResult {
        self.kernel_span_exporter
            .is_shutdown
            .store(true, Ordering::SeqCst);
        Ok(())
    }

    fn set_resource(&mut self, res: &opentelemetry_sdk::Resource) {
        self.kernel_span_exporter.resource = res.clone();
    }
}
