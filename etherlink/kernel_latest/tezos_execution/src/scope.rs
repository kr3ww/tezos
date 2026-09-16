// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! The Michelson scopes.
//!
//! A scope is the region between a snapshot being taken and its commit or
//! revert. The mirror is the `/tmp` copy of the safe roots that
//! [`SafeStorage`] writes to until `promote`; [`RuntimeKeyspaces::with_safe_host`]
//! lends its closure the keyspace handle rewrapped in it.
//!
//! [`CracOperationScope`] is generic over a [`ScopeHost`] carrier because it
//! only needs the durable host, while [`OperationScope`] pins the concrete
//! keyspace handle because it drives the keyspace frames and the mirror.

use crate::mir_ctx::TcCtx;
use tezos_evm_runtime::runtime_keyspaces::RuntimeKeyspaces;
use tezos_evm_runtime::safe_storage::SafeStorage;
use tezos_evm_runtime::snapshot::{KeyspaceHost, SafeKeyspace, SnapshotError};
use tezos_smart_rollup_host::path::OwnedPath;
use tezos_smart_rollup_host::runtime::RuntimeError;
use tezos_smart_rollup_host::storage::StorageV1;
use tezos_tezlink::operation_result::OperationError;
use tezosx_journal::TezosXJournal;

/// Reaches the durable host under one of the kernel's context values, so a
/// scope can perform the journal's snapshot writes through it.
pub trait ScopeHost {
    type Host: StorageV1;

    /// The host the snapshot writes go through.
    fn durable_host_mut(&mut self) -> &mut Self::Host;
}

impl<Host: StorageV1, KS> ScopeHost for RuntimeKeyspaces<'_, Host, KS> {
    type Host = Host;

    fn durable_host_mut(&mut self) -> &mut Host {
        self.host_mut()
    }
}

impl<Host: StorageV1, KS> ScopeHost for TcCtx<'_, '_, Host, KS> {
    type Host = Host;

    fn durable_host_mut(&mut self) -> &mut Host {
        self.rk.host_mut()
    }
}

/// How a scope's body asks it to close. Both variants carry the body's
/// value out to the caller of [`OperationScope::run`] or
/// [`CracOperationScope::run`].
pub enum Close<T> {
    /// Keep the writes made under the scope.
    Commit(T),
    /// Undo the writes made under the scope.
    Revert(T),
}

/// The scope of the Michelson side of a cross-runtime call.
///
/// Open snapshots a world-state subtree through the journal; close keeps the
/// writes made under it or restores the subtree.
pub struct CracOperationScope<'s, C: ScopeHost> {
    ctx: &'s mut C,
    journal: &'s mut TezosXJournal,
    index: usize,
}

impl<'s, C: ScopeHost> CracOperationScope<'s, C> {
    /// Open the scope: snapshot the subtree at `from_path`.
    fn open(
        ctx: &'s mut C,
        journal: &'s mut TezosXJournal,
        from_path: &OwnedPath,
    ) -> Result<Self, RuntimeError> {
        let index = journal
            .michelson
            .checkpoint(ctx.durable_host_mut(), from_path)?;
        Ok(Self {
            ctx,
            journal,
            index,
        })
    }

    /// Close the scope on success: `checkpoint_commit`, which drops the
    /// snapshots taken under this scope and keeps its own for the enclosing
    /// EVM frame to revert through.
    fn commit(self) -> Result<(), RuntimeError> {
        let Self {
            ctx,
            journal,
            index,
        } = self;
        journal
            .michelson
            .checkpoint_commit(ctx.durable_host_mut(), index)
    }

    /// Close the scope on failure: `checkpoint_revert`, restoring the subtree
    /// as it was at open.
    fn revert(self) -> Result<(), RuntimeError> {
        let Self {
            ctx,
            journal,
            index,
        } = self;
        journal
            .michelson
            .checkpoint_revert(ctx.durable_host_mut(), index)
    }

    /// The host handle and the journal, for callees that need both at once.
    pub fn parts_mut(&mut self) -> (&mut C, &mut TezosXJournal) {
        (&mut *self.ctx, &mut *self.journal)
    }

    /// Open the scope, run `body` over it, then commit or revert according
    /// to what `body` returns.
    ///
    /// An open failure returns before `body` runs. A body error reverts and
    /// is itself returned, unless the revert fails, in which case the
    /// revert's error is returned instead.
    pub fn run<T, E: From<RuntimeError>>(
        ctx: &'s mut C,
        journal: &'s mut TezosXJournal,
        from_path: &OwnedPath,
        body: impl FnOnce(&mut Self) -> Result<Close<T>, E>,
    ) -> Result<T, E> {
        let mut scope = Self::open(ctx, journal, from_path)?;
        match body(&mut scope) {
            Ok(Close::Commit(t)) => scope.commit().map(|()| t).map_err(E::from),
            Ok(Close::Revert(t)) => scope.revert().map(|()| t).map_err(E::from),
            Err(e) => {
                scope.revert()?;
                Err(e)
            }
        }
    }

    /// Open the scope and leave it to the enclosing EVM frame: its
    /// `commit_frame` or `revert_frame` disposes of the checkpoint.
    pub fn checkpoint_for_parent(
        ctx: &'s mut C,
        journal: &'s mut TezosXJournal,
        from_path: &OwnedPath,
    ) -> Result<(), RuntimeError> {
        let _scope = Self::open(ctx, journal, from_path)?;
        Ok(())
    }
}

/// A keyspace frame that fails to open or close is a storage failure, not an
/// invalid operation: it aborts the block.
fn frame_abort(err: SnapshotError) -> OperationError {
    OperationError::BlockAbort(format!("keyspace frame: {err:?}"))
}

/// The keyspace handle rewrapped in the operation mirror: what
/// [`RuntimeKeyspaces::with_safe_host`] lends its closure.
pub type SafeRk<'rk, 'host, 'ks, Host, KS> =
    RuntimeKeyspaces<'rk, SafeStorage<&'host mut Host>, &'ks mut KS>;

/// The phase of a Michelson operation a scope covers.
///
/// An operation runs in two phases, each under its own scope, and the
/// scopes close independently: the validation scope is committed before
/// the application scope opens, so reverting the application leaves the
/// validation writes in place.
#[derive(Clone, Copy, Debug)]
pub enum Phase {
    /// The operation is checked, the fee is debited.
    Validation,
    Application,
}

/// Which trace subtrees `commit` promotes.
#[derive(Clone, Copy, Debug)]
pub struct TracePromotion {
    /// The call tracer's output.
    pub tracing: bool,
    /// The per-transaction HTTP trace replay output.
    pub http_trace: bool,
}

impl TracePromotion {
    /// Promote no trace subtree.
    pub const fn none() -> Self {
        Self {
            tracing: false,
            http_trace: false,
        }
    }
}

/// The scope of one phase of a Michelson operation.
///
/// Open takes the operation mirror and one keyspace frame per keyspace; close
/// promotes both or rolls both back.
pub struct OperationScope<'s, 'rk, 'host, 'ks, Host, KS> {
    safe_rk: &'s mut SafeRk<'rk, 'host, 'ks, Host, KS>,
    journal: &'s mut TezosXJournal,
    phase: Phase,
    traces: TracePromotion,
    origination_index_before: u32,
}

impl<'s, 'rk, 'host, 'ks, Host, KS> OperationScope<'s, 'rk, 'host, 'ks, Host, KS>
where
    Host: KeyspaceHost<KS>,
    KS: SafeKeyspace,
{
    /// Open the scope: `start` the mirror, `checkpoint` every keyspace, record
    /// the origination index.
    ///
    /// `traces` is consumed by [`Self::commit`], `phase` by [`Self::revert`].
    /// No EVM frame covers this path, so nothing rolls the origination index
    /// back: it is captured here for [`Self::revert`] to restore.
    fn open(
        safe_rk: &'s mut SafeRk<'rk, 'host, 'ks, Host, KS>,
        journal: &'s mut TezosXJournal,
        phase: Phase,
        traces: TracePromotion,
    ) -> Result<Self, OperationError> {
        safe_rk.host_mut().start()?;
        safe_rk.checkpoint().map_err(frame_abort)?;
        let origination_index_before = journal.michelson.origination_index();
        Ok(Self {
            safe_rk,
            journal,
            phase,
            traces,
            origination_index_before,
        })
    }

    /// Close the scope on success, in this order: `commit_inner` → `promote` →
    /// `promote_trace` if `traces.tracing` → `promote_http_trace` if
    /// `traces.http_trace`.
    ///
    /// The trace subtrees are promoted only when their tracer is on.
    fn commit(self) -> Result<(), OperationError> {
        let Self {
            safe_rk, traces, ..
        } = self;
        safe_rk.commit_inner().map_err(frame_abort)?;
        safe_rk.host_mut().promote()?;
        if traces.tracing {
            safe_rk.host_mut().promote_trace()?;
        }
        if traces.http_trace {
            safe_rk.host_mut().promote_http_trace()?;
        }
        Ok(())
    }

    /// Close the scope on failure, in this order: `revert_inner` → `revert` →
    /// under [`Phase::Application`] only: `evm.clear()`,
    /// `reset_original_source()`, `restore_origination_index(index at open)`.
    ///
    /// The mirror rolls back durable storage only, so the in-memory journal
    /// state is restored by hand: the EVM journal, which would otherwise
    /// persist the writes of a backtracked operation; the cross-runtime
    /// originator, which must not reach the next operation; the origination
    /// index, which a backtracked batch must not consume.
    fn revert(self) -> Result<(), OperationError> {
        let Self {
            safe_rk,
            journal,
            phase,
            origination_index_before,
            ..
        } = self;
        safe_rk.revert_inner().map_err(frame_abort)?;
        safe_rk.host_mut().revert()?;
        if let Phase::Application = phase {
            journal.evm.clear();
            journal.reset_original_source();
            journal
                .michelson
                .restore_origination_index(origination_index_before);
        }
        Ok(())
    }

    /// The keyspace handle and the journal, for callees that need both at
    /// once.
    pub fn parts_mut(
        &mut self,
    ) -> (&mut SafeRk<'rk, 'host, 'ks, Host, KS>, &mut TezosXJournal) {
        (&mut *self.safe_rk, &mut *self.journal)
    }

    /// The keyspace handle.
    pub fn rk_mut(&mut self) -> &mut SafeRk<'rk, 'host, 'ks, Host, KS> {
        &mut *self.safe_rk
    }

    /// Open the scope, run `body` over it, then commit or revert according
    /// to what `body` returns.
    ///
    /// An open failure returns before `body` runs. A body error reverts and
    /// is itself returned, unless the revert fails, in which case the
    /// revert's error is returned instead.
    pub fn run<T, E: From<OperationError>>(
        safe_rk: &'s mut SafeRk<'rk, 'host, 'ks, Host, KS>,
        journal: &'s mut TezosXJournal,
        phase: Phase,
        traces: TracePromotion,
        body: impl FnOnce(&mut Self) -> Result<Close<T>, E>,
    ) -> Result<T, E> {
        let mut scope = Self::open(safe_rk, journal, phase, traces)?;
        match body(&mut scope) {
            Ok(Close::Commit(t)) => scope.commit().map(|()| t).map_err(E::from),
            Ok(Close::Revert(t)) => scope.revert().map(|()| t).map_err(E::from),
            Err(e) => {
                scope.revert()?;
                Err(e)
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::context::TEZOS_ACCOUNTS_ROOT;
    use tezos_evm_runtime::runtime::MockKernelHost;
    use tezos_evm_runtime::runtime_keyspaces::MockRuntimeKeyspaces;
    use tezos_smart_rollup_host::path::{concat, RefPath};
    use tezos_smart_rollup_host::storage::StorageV1;
    use tezosx_interfaces::RuntimeId;

    /// A key under the snapshotted subtree.
    fn probe() -> OwnedPath {
        concat(&TEZOS_ACCOUNTS_ROOT, &RefPath::assert_from(b"/probe"))
            .expect("the probe path is built")
    }

    fn world_state() -> OwnedPath {
        OwnedPath::from(TEZOS_ACCOUNTS_ROOT)
    }

    #[test]
    fn commit_keeps_the_writes() {
        let mut host = MockKernelHost::default();
        let mut rk = MockRuntimeKeyspaces::init(&mut host).expect("the handle is built");
        let mut journal = TezosXJournal::mock(RuntimeId::Ethereum);
        rk.host_mut()
            .store_write_all(&probe(), b"before")
            .expect("the probe is written");

        CracOperationScope::run(
            &mut rk,
            &mut journal,
            &world_state(),
            |scope| -> Result<Close<()>, RuntimeError> {
                let (ctx, _journal) = scope.parts_mut();
                ctx.host_mut()
                    .store_write_all(&probe(), b"inside")
                    .expect("the write goes through");
                Ok(Close::Commit(()))
            },
        )
        .expect("the scope is committed");

        assert_eq!(
            rk.host_mut()
                .store_read_all(&probe())
                .expect("the probe is readable"),
            b"inside"
        );
    }

    #[test]
    fn revert_restores_the_subtree() {
        let mut host = MockKernelHost::default();
        let mut rk = MockRuntimeKeyspaces::init(&mut host).expect("the handle is built");
        let mut journal = TezosXJournal::mock(RuntimeId::Ethereum);
        rk.host_mut()
            .store_write_all(&probe(), b"before")
            .expect("the probe is written");

        CracOperationScope::run(
            &mut rk,
            &mut journal,
            &world_state(),
            |scope| -> Result<Close<()>, RuntimeError> {
                let (ctx, _journal) = scope.parts_mut();
                ctx.host_mut()
                    .store_write_all(&probe(), b"inside")
                    .expect("the write goes through");
                Ok(Close::Revert(()))
            },
        )
        .expect("the scope is reverted");

        assert_eq!(
            rk.host_mut()
                .store_read_all(&probe())
                .expect("the probe survives"),
            b"before"
        );
    }

    #[test]
    fn run_reverts_when_the_body_errs() {
        let mut host = MockKernelHost::default();
        let mut rk = MockRuntimeKeyspaces::init(&mut host).expect("the handle is built");
        let mut journal = TezosXJournal::mock(RuntimeId::Ethereum);
        rk.host_mut()
            .store_write_all(&probe(), b"before")
            .expect("the probe is written");

        let result = CracOperationScope::run(
            &mut rk,
            &mut journal,
            &world_state(),
            |scope| -> Result<Close<()>, RuntimeError> {
                let (ctx, _journal) = scope.parts_mut();
                ctx.host_mut()
                    .store_write_all(&probe(), b"inside")
                    .expect("the write goes through");
                Err(RuntimeError::PathNotFound)
            },
        );

        assert!(matches!(result, Err(RuntimeError::PathNotFound)));
        assert_eq!(
            rk.host_mut()
                .store_read_all(&probe())
                .expect("the probe survives"),
            b"before"
        );
    }

    #[test]
    fn run_returns_the_bodys_value_after_a_revert() {
        let mut host = MockKernelHost::default();
        let mut rk = MockRuntimeKeyspaces::init(&mut host).expect("the handle is built");
        let mut journal = TezosXJournal::mock(RuntimeId::Ethereum);
        rk.host_mut()
            .store_write_all(&probe(), b"before")
            .expect("the probe is written");

        let value = CracOperationScope::run(
            &mut rk,
            &mut journal,
            &world_state(),
            |scope| -> Result<Close<u8>, RuntimeError> {
                let (ctx, _journal) = scope.parts_mut();
                ctx.host_mut()
                    .store_write_all(&probe(), b"inside")
                    .expect("the write goes through");
                Ok(Close::Revert(42))
            },
        )
        .expect("the scope is reverted");

        assert_eq!(value, 42);
        assert_eq!(
            rk.host_mut()
                .store_read_all(&probe())
                .expect("the probe survives"),
            b"before"
        );
    }

    #[test]
    fn a_checkpoint_for_parent_is_reverted_by_the_enclosing_frame() {
        let mut host = MockKernelHost::default();
        let mut rk = MockRuntimeKeyspaces::init(&mut host).expect("the handle is built");
        let mut journal = TezosXJournal::mock(RuntimeId::Ethereum);
        rk.host_mut()
            .store_write_all(&probe(), b"before")
            .expect("the probe is written");

        journal.michelson.push_external_checkpoint();
        CracOperationScope::checkpoint_for_parent(&mut rk, &mut journal, &world_state())
            .expect("the checkpoint is taken");
        rk.host_mut()
            .store_write_all(&probe(), b"inside")
            .expect("the write goes through");
        journal
            .michelson
            .revert_frame(rk.host_mut())
            .expect("the frame is reverted");

        assert_eq!(
            rk.host_mut()
                .store_read_all(&probe())
                .expect("the probe survives"),
            b"before"
        );
    }

    #[test]
    fn a_committed_operation_scope_keeps_its_writes() {
        use tezos_evm_runtime::safe_storage::TMP_PATH;

        let mut host = MockKernelHost::default();
        let mut rk = MockRuntimeKeyspaces::init(&mut host).expect("the handle is built");
        let mut journal = TezosXJournal::mock(RuntimeId::Ethereum);
        // The mirror copies the safe roots: the subtree must exist.
        rk.host_mut()
            .store_write_all(&probe(), b"before")
            .expect("the probe is written");

        rk.with_safe_host(vec![world_state()], |safe_rk| {
            OperationScope::run(
                safe_rk,
                &mut journal,
                Phase::Application,
                TracePromotion::none(),
                |scope| -> Result<Close<()>, OperationError> {
                    scope
                        .rk_mut()
                        .host_mut()
                        .store_write_all(&probe(), b"inside")
                        .expect("the write goes through");
                    Ok(Close::Commit(()))
                },
            )
            .expect("the scope is committed");
        });

        assert_eq!(
            rk.host_mut()
                .store_read_all(&probe())
                .expect("the probe is readable"),
            b"inside"
        );
        assert!(
            rk.host_mut()
                .store_has(&TMP_PATH)
                .expect("/tmp is readable")
                .is_none(),
            "a committed scope leaves no `/tmp` behind"
        );
    }

    #[test]
    fn a_committed_operation_scope_promotes_the_enabled_traces() {
        use tezos_evm_runtime::safe_storage::{safe_path, TRACE_PATH};

        // Where a write to `TRACE_PATH` lands while the mirror is open.
        let mirrored_trace_path =
            safe_path(&TRACE_PATH).expect("the mirrored path is built");

        let mut host = MockKernelHost::default();
        let mut rk = MockRuntimeKeyspaces::init(&mut host).expect("the handle is built");
        let mut journal = TezosXJournal::mock(RuntimeId::Ethereum);
        rk.host_mut()
            .store_write_all(&probe(), b"before")
            .expect("the probe is written");

        rk.with_safe_host(vec![world_state()], |safe_rk| {
            OperationScope::run(
                safe_rk,
                &mut journal,
                Phase::Application,
                TracePromotion {
                    tracing: true,
                    http_trace: false,
                },
                |scope| -> Result<Close<()>, OperationError> {
                    scope
                        .rk_mut()
                        .host_mut()
                        .store_write_all(&TRACE_PATH, b"trace")
                        .expect("the trace is written");
                    Ok(Close::Commit(()))
                },
            )
            .expect("the scope is committed");
        });

        assert_eq!(
            rk.host_mut()
                .store_read_all(&TRACE_PATH)
                .expect("the trace is readable"),
            b"trace",
            "the trace subtree is promoted out of the mirror"
        );
        assert!(
            rk.host_mut()
                .store_has(&mirrored_trace_path)
                .expect("the mirrored trace is readable")
                .is_none(),
            "nothing is left under `/tmp` for the promoted trace"
        );
    }

    #[test]
    fn a_committed_operation_scope_leaves_the_disabled_traces_in_the_mirror() {
        use tezos_evm_runtime::safe_storage::{safe_path, TRACE_PATH};

        // Where a write to `TRACE_PATH` lands while the mirror is open.
        let mirrored_trace_path =
            safe_path(&TRACE_PATH).expect("the mirrored path is built");

        let mut host = MockKernelHost::default();
        let mut rk = MockRuntimeKeyspaces::init(&mut host).expect("the handle is built");
        let mut journal = TezosXJournal::mock(RuntimeId::Ethereum);
        rk.host_mut()
            .store_write_all(&probe(), b"before")
            .expect("the probe is written");

        rk.with_safe_host(vec![world_state()], |safe_rk| {
            OperationScope::run(
                safe_rk,
                &mut journal,
                Phase::Application,
                TracePromotion::none(),
                |scope| -> Result<Close<()>, OperationError> {
                    scope
                        .rk_mut()
                        .host_mut()
                        .store_write_all(&TRACE_PATH, b"trace")
                        .expect("the trace is written");
                    Ok(Close::Commit(()))
                },
            )
            .expect("the scope is committed");
        });

        assert!(
            rk.host_mut()
                .store_has(&TRACE_PATH)
                .expect("the trace is readable")
                .is_none(),
            "a scope with the tracer off promotes no trace"
        );
        assert!(
            rk.host_mut()
                .store_has(&mirrored_trace_path)
                .expect("the mirrored trace is readable")
                .is_some(),
            "the trace written with the tracer off stays under `/tmp`"
        );
    }

    #[test]
    fn a_reverted_application_scope_gives_the_origination_indices_back() {
        let mut host = MockKernelHost::default();
        let mut rk = MockRuntimeKeyspaces::init(&mut host).expect("the handle is built");
        let mut journal = TezosXJournal::mock(RuntimeId::Ethereum);
        rk.host_mut()
            .store_write_all(&probe(), b"before")
            .expect("the probe is written");
        let index_before = journal.michelson.origination_index();

        rk.with_safe_host(vec![world_state()], |safe_rk| {
            OperationScope::run(
                safe_rk,
                &mut journal,
                Phase::Application,
                TracePromotion::none(),
                |scope| -> Result<Close<()>, OperationError> {
                    let (rk, jnl) = scope.parts_mut();
                    rk.host_mut()
                        .store_write_all(&probe(), b"inside")
                        .expect("the write goes through");
                    jnl.michelson.next_origination_index();
                    Ok(Close::Revert(()))
                },
            )
            .expect("the scope is reverted");
        });

        assert_eq!(
            rk.host_mut()
                .store_read_all(&probe())
                .expect("the probe survives"),
            b"before"
        );
        assert_eq!(journal.michelson.origination_index(), index_before);
    }

    /// Guards the shared-journal case: an operation dispatched from the EVM
    /// runs on that execution's journal.
    #[test]
    fn a_reverted_validation_scope_leaves_the_origination_index_alone() {
        let mut host = MockKernelHost::default();
        let mut rk = MockRuntimeKeyspaces::init(&mut host).expect("the handle is built");
        let mut journal = TezosXJournal::mock(RuntimeId::Ethereum);
        rk.host_mut()
            .store_write_all(&probe(), b"before")
            .expect("the probe is written");
        let index_before = journal.michelson.origination_index();

        rk.with_safe_host(vec![world_state()], |safe_rk| {
            OperationScope::run(
                safe_rk,
                &mut journal,
                Phase::Validation,
                TracePromotion::none(),
                |scope| -> Result<Close<()>, OperationError> {
                    let (_rk, jnl) = scope.parts_mut();
                    jnl.michelson.next_origination_index();
                    Ok(Close::Revert(()))
                },
            )
            .expect("the scope is reverted");
        });

        assert_eq!(journal.michelson.origination_index(), index_before + 1);
    }
}
