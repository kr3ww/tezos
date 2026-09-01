// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! [`RuntimeKeyspaces`]: the storage handle threaded through kernel execution.
//!
//! It holds the host and the keyspaces the execution reads and writes, and
//! lends them out one at a time. [`RuntimeKeyspaces::init`] builds it, and is
//! the only keyspace load of a kernel invocation.

use std::borrow::{Borrow, BorrowMut};

use tezos_evm_logging::set_global_verbosity;
use thiserror::Error;

use tezos_smart_rollup_host::path::OwnedPath;
use tezos_smart_rollup_host::runtime::RuntimeError;
use tezos_smart_rollup_host::storage::StorageV1;
use tezos_smart_rollup_keyspace::{KeySpaceLoader, Name};
use tezos_smart_rollup_mock::MockHost;

use crate::runtime::{read_logs_verbosity, KernelHost, MockKernelHost};
use crate::safe_storage::SafeStorage;
use crate::snapshot::{SafeKeyspace, SnapshotError, SnapshottedKeySpace};

/// Name of the `/base` keyspace, holding kernel configuration and
/// node-interaction values that do not belong to any world state.
pub const BASE_KEYSPACE_NAME: Name = Name::from_static("/base");

/// Name of the `/evm/eth_accounts` keyspace, holding the EVM runtime's
/// account state.
pub const ETH_ACCOUNTS_KEYSPACE_NAME: Name = Name::from_static("/evm/eth_accounts");

/// Storage handle threaded through kernel execution.
pub struct RuntimeKeyspaces<Host, KS> {
    /// The durable host, which also loads the working copies.
    host: Host,
    /// The `/base` keyspace, which no frame covers.
    base: KS,
    /// The keyspaces a block opens a frame on.
    keyspaces: Keyspaces<KS>,
}

impl<Host, KS> RuntimeKeyspaces<Host, KS> {
    /// Returns the `/base` keyspace.
    pub fn base(&self) -> &KS {
        &self.base
    }

    /// Returns the `/base` keyspace, mutably.
    pub fn base_mut(&mut self) -> &mut KS {
        &mut self.base
    }

    /// Returns the `/evm/eth_accounts` keyspace.
    pub fn eth_accounts(&self) -> &KS {
        &self.keyspaces.eth_accounts
    }

    /// Returns the `/evm/eth_accounts` keyspace, mutably.
    pub fn eth_accounts_mut(&mut self) -> &mut KS {
        &mut self.keyspaces.eth_accounts
    }

    /// Returns the host, for the durable accesses that have no keyspace yet.
    pub fn host(&self) -> &Host {
        &self.host
    }

    /// Returns the host, for the durable accesses that have no keyspace yet.
    pub fn host_mut(&mut self) -> &mut Host {
        &mut self.host
    }

    /// Opens a frame on every keyspace.
    ///
    /// Errors as [`SafeKeyspace::checkpoint`] does. On `Err` some keyspaces are
    /// framed and some are not, so the caller must abort the run.
    pub fn checkpoint(&mut self) -> Result<(), SnapshotError>
    where
        KS: SafeKeyspace,
        Host: KeySpaceLoader<KeySpace = KS::Live>,
    {
        for keyspace in self.keyspaces.iter_mut() {
            keyspace.checkpoint(&mut self.host)?;
        }
        Ok(())
    }

    /// Reopens the frame a previous run left open on every keyspace, in place
    /// of [`Self::checkpoint`].
    ///
    /// Only call it when a block in progress in storage proves the frames
    /// exist; [`SafeKeyspace::resume`] says what happens when they do not, and
    /// which errors it returns. On `Err` some keyspaces are reopened and some
    /// are not, so the caller must abort the run.
    pub fn resume(&mut self) -> Result<(), SnapshotError>
    where
        KS: SafeKeyspace,
        Host: KeySpaceLoader<KeySpace = KS::Live>,
    {
        for keyspace in self.keyspaces.iter_mut() {
            keyspace.resume(&mut self.host)?;
        }
        Ok(())
    }

    /// Moves the innermost frame of every keyspace into the layer below it.
    ///
    /// Errors as [`SafeKeyspace::commit_inner`] does.
    pub fn commit_inner(&mut self) -> Result<(), SnapshotError>
    where
        KS: SafeKeyspace,
    {
        for keyspace in self.keyspaces.iter_mut() {
            keyspace.commit_inner()?;
        }
        Ok(())
    }

    /// Deletes the innermost frame of every keyspace.
    ///
    /// Errors as [`SafeKeyspace::revert_inner`] does.
    pub fn revert_inner(&mut self) -> Result<(), SnapshotError>
    where
        KS: SafeKeyspace,
    {
        for keyspace in self.keyspaces.iter_mut() {
            keyspace.revert_inner()?;
        }
        Ok(())
    }

    /// Checks that every keyspace holds exactly `expected` open frames.
    ///
    /// A scope passes the depth it opened at, to catch a callee that left a
    /// frame open or closed one it did not open.
    ///
    /// Errors with [`UnexpectedDepth`] on the first keyspace at another depth.
    pub fn check_depth(&self, expected: usize) -> Result<(), UnexpectedDepth>
    where
        KS: SafeKeyspace,
    {
        for keyspace in self.keyspaces.iter() {
            let depth = keyspace.depth();
            if depth != expected {
                return Err(UnexpectedDepth {
                    name: keyspace.name().clone(),
                    depth,
                    expected,
                });
            }
        }
        Ok(())
    }

    /// Wraps the host in the `/tmp` copy ([`SafeStorage`]) and borrows the
    /// keyspaces alongside it, for the scope of one block.
    pub fn to_safe_host(
        &mut self,
        world_states: Vec<OwnedPath>,
    ) -> RuntimeKeyspaces<SafeStorage<&mut Host>, &mut KS> {
        RuntimeKeyspaces {
            host: SafeStorage {
                host: &mut self.host,
                world_states,
            },
            base: &mut self.base,
            keyspaces: Keyspaces {
                eth_accounts: &mut self.keyspaces.eth_accounts,
            },
        }
    }
}

/// A keyspace holds a different number of open frames than the caller expected.
#[derive(Debug, PartialEq, Eq, Error)]
#[error("{name} holds {depth} open frame(s), expected {expected}")]
pub struct UnexpectedDepth {
    /// The keyspace found at the wrong depth.
    pub name: Name,
    /// Open frames it holds.
    pub depth: usize,
    /// Open frames the caller expected.
    pub expected: usize,
}

/// What [`RuntimeKeyspaces::revert_both`] could not revert.
#[derive(Debug, Error)]
pub enum RevertError {
    /// The `/tmp` copy could not be dropped.
    #[error("cannot revert the `/tmp` copy: {0:?}")]
    TmpCopy(RuntimeError),
    /// A keyspace frame could not be closed.
    #[error("cannot revert the keyspace frames: {0}")]
    Frames(#[from] SnapshotError),
}

/// What [`RuntimeKeyspaces::promote_both`] could not promote. Each variant says
/// how far the promotion got.
#[derive(Debug, Error)]
pub enum PromoteError {
    /// The `/tmp` copy could not be moved onto the paths it shadows. The frame
    /// is untouched.
    #[error("cannot promote the `/tmp` copy: {0:?}")]
    TmpCopy(RuntimeError),
    /// A keyspace frame could not be closed, after the `/tmp` copy was
    /// promoted.
    #[error("cannot promote the keyspace frames: {0}")]
    Frames(#[from] SnapshotError),
}

impl<Host, KS> RuntimeKeyspaces<SafeStorage<&mut Host>, KS>
where
    Host: StorageV1,
    KS: SafeKeyspace,
{
    /// Drops both sets of writes: deletes the `/tmp` copy and reverts the one
    /// frame this scope opened.
    ///
    /// Exactly one frame: a nested scope shares the stack with the block around
    /// it, and closing more would revert the block's own frame. Use
    /// [`Self::check_depth`] to detect a frame a callee left open.
    ///
    /// Both reverts are attempted before either failure is reported.
    pub fn revert_both(&mut self) -> Result<(), RevertError> {
        let tmp_copy = self.host_mut().revert();
        let frames = self.revert_inner();
        tmp_copy.map_err(RevertError::TmpCopy)?;
        frames?;
        Ok(())
    }

    /// Keeps both sets of writes: moves the `/tmp` copy onto the paths it
    /// shadows, then commits the one frame this scope opened.
    ///
    /// Exactly one frame, as in [`Self::revert_both`]. The `/tmp` copy goes
    /// first: when it fails the frame is left open, so the caller can still
    /// revert the block.
    ///
    /// The two moves are separate storage calls. A run interrupted between them
    /// leaves the paths promoted but the frame open, and nothing repairs that
    /// state.
    pub fn promote_both(&mut self) -> Result<(), PromoteError> {
        self.host_mut().promote().map_err(PromoteError::TmpCopy)?;
        self.commit_inner()?;
        Ok(())
    }
}

impl<R, H>
    RuntimeKeyspaces<
        KernelHost<R, H>,
        SnapshottedKeySpace<<KernelHost<R, H> as KeySpaceLoader>::KeySpace>,
    >
where
    KernelHost<R, H>: KeySpaceLoader,
    H: BorrowMut<R> + Borrow<R>,
{
    /// Builds the kernel host over `host`, loads the keyspaces, and applies the
    /// log verbosity recorded under `/base`.
    ///
    /// This is the only keyspace load of a kernel invocation. Every keyspace
    /// starts with an empty stack: only a block in progress in storage proves
    /// that a previous run left a frame open, and the caller that finds one
    /// reopens the frame with [`Self::resume`].
    ///
    /// Errors with [`SnapshotError::Loader`] when a keyspace cannot be loaded,
    /// and with [`SnapshotError::InvalidName`] as [`SnapshottedKeySpace::new`]
    /// does.
    pub fn init(host: H) -> Result<Self, SnapshotError> {
        let mut host = KernelHost::init(host);
        let base = host.load_or_create(BASE_KEYSPACE_NAME)?;
        set_global_verbosity(read_logs_verbosity(&base));
        let base = SnapshottedKeySpace::new(base)?;
        let eth_accounts = host.load_or_create(ETH_ACCOUNTS_KEYSPACE_NAME)?;
        let eth_accounts = SnapshottedKeySpace::new(eth_accounts)?;
        Ok(Self {
            host,
            base,
            keyspaces: Keyspaces { eth_accounts },
        })
    }
}

/// The keyspaces under transactional control. `/base` is not one of them: no
/// frame is ever opened on it, so its writes reach durable storage as they are
/// made. Reverting it would drop blueprints from an inbox level that cannot be
/// read twice.
///
/// A field of its own so that `self.host` and `self.keyspaces` can be
/// borrowed at the same time.
struct Keyspaces<KS> {
    eth_accounts: KS,
}

impl<KS> Keyspaces<KS> {
    /// Returns each keyspace in turn. Putting a keyspace under transactional
    /// control means adding an entry here.
    fn iter_mut(&mut self) -> impl Iterator<Item = &mut KS> {
        [&mut self.eth_accounts].into_iter()
    }

    /// Immutable counterpart of [`Self::iter_mut`].
    fn iter(&self) -> impl Iterator<Item = &KS> {
        [&self.eth_accounts].into_iter()
    }
}

/// A keyspace a [`MockKernelHost`] mints, for the tests.
pub type MockKeySpace = SnapshottedKeySpace<<MockKernelHost as KeySpaceLoader>::KeySpace>;

/// The handle a [`MockKernelHost`] mints, for the tests.
pub type MockRuntimeKeyspaces = RuntimeKeyspaces<MockKernelHost, MockKeySpace>;

/// Handle over a fresh mock host, for the tests.
impl Default for MockRuntimeKeyspaces {
    fn default() -> Self {
        Self::init(MockHost::default()).expect("failed to init the runtime keyspaces")
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tezos_smart_rollup_host::path::RefPath;
    use tezos_smart_rollup_host::storage::StorageV1;
    use tezos_smart_rollup_keyspace::{Key, KeySpace};

    /// A key of the `/evm/eth_accounts` keyspace, and the durable path it
    /// resolves to. Reading the path goes around the keyspace, which is how a
    /// test tells the durable root from the working copy over it.
    const PROBE: Key = Key::from_static(b"/probe");
    const PROBE_PATH: RefPath = RefPath::assert_from(b"/evm/eth_accounts/probe");

    /// A key of `/base`, which no frame ever covers.
    const BASE_PROBE: Key = Key::from_static(b"/probe");
    const BASE_PROBE_PATH: RefPath = RefPath::assert_from(b"/base/probe");

    #[test]
    fn frames_cover_the_eth_accounts_keyspace() {
        let mut rk = MockRuntimeKeyspaces::default();
        rk.eth_accounts_mut().set(&PROBE, b"before").unwrap();

        rk.checkpoint().unwrap();
        rk.eth_accounts_mut().set(&PROBE, b"inside").unwrap();
        rk.revert_inner().unwrap();

        assert_eq!(rk.eth_accounts().get(&PROBE), Some(b"before".to_vec()));
    }

    #[test]
    fn an_open_frame_keeps_its_writes_off_the_durable_root() {
        let mut rk = MockRuntimeKeyspaces::default();
        rk.eth_accounts_mut().set(&PROBE, b"before").unwrap();

        rk.checkpoint().unwrap();
        rk.eth_accounts_mut().set(&PROBE, b"inside").unwrap();

        // A run cut short here leaves the durable root at its last committed
        // state, so there is nothing for the next run to undo.
        assert_eq!(
            rk.host_mut().store_read_all(&PROBE_PATH).unwrap(),
            b"before"
        );

        rk.commit_inner().unwrap();
        assert_eq!(
            rk.host_mut().store_read_all(&PROBE_PATH).unwrap(),
            b"inside"
        );
    }

    /// A handle over a borrowed host, so two runs can share one storage the way
    /// two `kernel_run` calls share the durable state.
    type BorrowedKeyspaces<'a> = RuntimeKeyspaces<
        KernelHost<MockHost, &'a mut MockHost>,
        SnapshottedKeySpace<
            <KernelHost<MockHost, &'a mut MockHost> as KeySpaceLoader>::KeySpace,
        >,
    >;

    fn run_over(host: &mut MockHost) -> BorrowedKeyspaces<'_> {
        BorrowedKeyspaces::init(host).expect("failed to init the runtime keyspaces")
    }

    #[test]
    fn resume_takes_the_frame_back_between_runs() {
        let mut host = MockHost::default();
        {
            let mut rk = run_over(&mut host);
            rk.checkpoint().unwrap();
            rk.eth_accounts_mut().set(&PROBE, b"mid-block").unwrap();
            // A reboot ends the run here: the in-memory handles are lost, the
            // copies stay in storage.
        }

        let mut rk = run_over(&mut host);
        rk.resume().unwrap();

        assert_eq!(rk.eth_accounts().get(&PROBE), Some(b"mid-block".to_vec()));
        rk.commit_inner().unwrap();
        assert_eq!(
            rk.host_mut().store_read_all(&PROBE_PATH).unwrap(),
            b"mid-block"
        );
    }

    #[test]
    fn a_run_cut_short_leaves_the_durable_root_alone() {
        let mut host = MockHost::default();
        {
            let mut rk = run_over(&mut host);
            rk.eth_accounts_mut().set(&PROBE, b"committed").unwrap();
            rk.checkpoint().unwrap();
            rk.eth_accounts_mut().set(&PROBE, b"half-written").unwrap();
            // The PVM cuts the run short here: no frame closes, and the next
            // run has nothing to repair.
        }

        let mut rk = run_over(&mut host);
        assert_eq!(rk.eth_accounts().get(&PROBE), Some(b"committed".to_vec()));
        assert_eq!(
            rk.host_mut().store_read_all(&PROBE_PATH).unwrap(),
            b"committed"
        );
    }

    #[test]
    fn a_scope_finds_the_depth_it_entered_at() {
        let mut rk = MockRuntimeKeyspaces::default();
        rk.checkpoint().unwrap();
        let scope = 1;
        rk.check_depth(scope).unwrap();

        // A callee that opens and closes its own frame leaves the scope where
        // it found it.
        rk.checkpoint().unwrap();
        rk.commit_inner().unwrap();
        rk.check_depth(scope).unwrap();

        // A callee that leaves its frame open is caught, with both depths.
        rk.checkpoint().unwrap();
        assert_eq!(
            rk.check_depth(scope),
            Err(UnexpectedDepth {
                name: ETH_ACCOUNTS_KEYSPACE_NAME,
                depth: 2,
                expected: 1,
            })
        );

        // A callee that closed too many frames is caught too.
        rk.revert_inner().unwrap();
        rk.revert_inner().unwrap();
        assert_eq!(
            rk.check_depth(scope),
            Err(UnexpectedDepth {
                name: ETH_ACCOUNTS_KEYSPACE_NAME,
                depth: 0,
                expected: 1,
            })
        );
    }

    /// A key of the `/evm/world_state` root, which the `/tmp` copy shadows
    /// and no keyspace covers.
    const WORLD_STATE_PATH: RefPath = RefPath::assert_from(b"/evm/world_state/probe");

    #[test]
    fn promote_both_keeps_the_tmp_copy_and_the_frame() {
        use crate::safe_storage::ETHERLINK_SAFE_STORAGE_ROOT_PATH;

        let mut rk = MockRuntimeKeyspaces::default();
        rk.host_mut()
            .store_write_all(&WORLD_STATE_PATH, b"before")
            .unwrap();
        rk.eth_accounts_mut().set(&PROBE, b"before").unwrap();

        {
            let mut scope =
                rk.to_safe_host(vec![OwnedPath::from(ETHERLINK_SAFE_STORAGE_ROOT_PATH)]);
            scope.host_mut().start().unwrap();
            scope.checkpoint().unwrap();

            scope
                .host_mut()
                .store_write_all(&WORLD_STATE_PATH, b"in-block")
                .unwrap();
            scope.eth_accounts_mut().set(&PROBE, b"in-block").unwrap();

            scope.promote_both().unwrap();
            scope.check_depth(0).unwrap();
        }

        // Both the shadowed path and the keyspace kept the block's writes.
        assert_eq!(
            rk.host_mut().store_read_all(&WORLD_STATE_PATH).unwrap(),
            b"in-block"
        );
        assert_eq!(
            rk.host_mut().store_read_all(&PROBE_PATH).unwrap(),
            b"in-block"
        );
    }

    #[test]
    fn revert_both_leaves_both_roots_where_they_were() {
        use crate::safe_storage::ETHERLINK_SAFE_STORAGE_ROOT_PATH;

        let mut rk = MockRuntimeKeyspaces::default();
        rk.host_mut()
            .store_write_all(&WORLD_STATE_PATH, b"before")
            .unwrap();
        rk.eth_accounts_mut().set(&PROBE, b"before").unwrap();

        {
            let mut scope =
                rk.to_safe_host(vec![OwnedPath::from(ETHERLINK_SAFE_STORAGE_ROOT_PATH)]);
            scope.host_mut().start().unwrap();
            scope.checkpoint().unwrap();

            scope
                .host_mut()
                .store_write_all(&WORLD_STATE_PATH, b"in-block")
                .unwrap();
            scope.eth_accounts_mut().set(&PROBE, b"in-block").unwrap();

            scope.revert_both().unwrap();
            scope.check_depth(0).unwrap();
        }

        assert_eq!(
            rk.host_mut().store_read_all(&WORLD_STATE_PATH).unwrap(),
            b"before"
        );
        assert_eq!(
            rk.host_mut().store_read_all(&PROBE_PATH).unwrap(),
            b"before"
        );
    }

    #[test]
    fn base_is_write_through() {
        let mut rk = MockRuntimeKeyspaces::default();
        rk.checkpoint().unwrap();
        rk.base_mut().set(&BASE_PROBE, b"blueprint").unwrap();

        // `/base` is under no frame: reverting it would drop blueprints from an
        // inbox level that cannot be read twice.
        rk.revert_inner().unwrap();
        assert_eq!(
            rk.host_mut().store_read_all(&BASE_PROBE_PATH).unwrap(),
            b"blueprint"
        );
    }
}
