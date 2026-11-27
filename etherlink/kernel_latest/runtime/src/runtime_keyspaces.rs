// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! [`RuntimeKeyspaces`]: the storage handle threaded through kernel execution.
//!
//! It borrows the host and holds the keyspaces the execution reads and
//! writes, and lends them out one at a time. [`RuntimeKeyspaces::init`]
//! builds it over any [`KeySpaceLoader`]: the live host, or a
//! [`SafeStorage`](crate::safe_storage::SafeStorage) whose `/tmp` mirror then
//! covers the keyspaces.
//!
//! The keyspaces are `/evm/eth_accounts` and `/tez/tez_accounts`, the account
//! state of the two runtimes, and `/evm/world_state` and `/tez/world_state`,
//! their chain-level state. `/common_world_state` holds the chain-level state
//! that the runtimes share.
//!
//! `trace` and `__http_trace` are reserved children of `/evm/world_state`:
//! they hold the node-local output of `debug_trace*` and `http_trace*`, and
//! only exist on the throwaway states of a replay or a simulation.
//!
//! [`RuntimeKeyspaces::start_safe`] gives a safe copy of a handle: a handle
//! of its own, over copies of the keyspaces under `/tmp` and the prefix of
//! the handle, whose raw accesses go under that same prefix (see
//! [`RawHost`]). It is closed by [`RuntimeKeyspaces::into_keyspaces`] and
//! [`RuntimeKeyspaces::promote_from`] on the handle it copies, which keep
//! its writes, or by [`RuntimeKeyspaces::revert_safe`], which drops them.
//! Safe copies nest: a copy of a copy is under `/tmp/tmp`.
//!
//! Each big map has a keyspace of its own, `/tez/big_maps/{id}`. A handle
//! loads it on first access through [`RuntimeKeyspaces::big_map`] or
//! [`RuntimeKeyspaces::big_map_mut`], so the maps never accessed are never
//! loaded. A safe copy loads its own copy of a map, under its prefix, on
//! first access too: it fills it from the map of the handle it copies, which
//! loads it the same way if it has not yet. [`RuntimeKeyspaces::promote_from`]
//! moves the maps a copy loaded over the ones of the handle it copies, and
//! [`RuntimeKeyspaces::revert_safe`] clears them. The Michelson savepoints,
//! from [`RuntimeKeyspaces::michelson_savepoint`], cover `/tez/tez_accounts`
//! and the big maps loaded together: a map loaded while savepoints are open
//! takes one backup, which stands for all of them.
//!
//! The maps a handle loaded are held in memory, and a safe copy can outlive
//! the kernel run that started it: a block spans several runs. So a safe
//! copy also records the id of each map it loads, in its `/tez/world_state`,
//! and [`RuntimeKeyspaces::resume_safe`] loads them again after a reboot.
//!
//! `/tmp` is reserved under every handle: a raw access to a path under `/tmp`
//! lands under the prefix of the next safe copy, which deletes it when it
//! starts or closes.
//!
//! [`BlueprintKeyspaces`] is the handle of the stages before block production:
//! it holds `/base`, `/tez/world_state` and `/evm/world_state`, loaded on the
//! live host, and [`BlueprintKeyspaces::into_base`] keeps only `/base` once
//! the execution loads a [`RuntimeKeyspaces`].

use std::collections::btree_map::Entry;
use std::collections::{BTreeMap, BTreeSet};
use std::fmt;

use tezos_smart_rollup_host::path::{concat, OwnedPath, RefPath};
use tezos_smart_rollup_host::runtime::RuntimeError;
use tezos_smart_rollup_host::storage::StorageV1;
use tezos_smart_rollup_keyspace::{
    Key, KeySpace, KeySpaceError, KeySpaceLoader, KeySpaceLoaderError, Name,
};

use crate::raw_host::RawHost;
use crate::runtime::MockKernelHost;
use crate::safe_storage::TMP_PATH;
use crate::snapshot::{Snapshot, SnapshotError};

/// Name of the `/base` keyspace, holding kernel configuration and
/// node-interaction values that do not belong to any world state.
pub const BASE_KEYSPACE_NAME: Name = Name::from_static("/base");

/// Durable root of the `/evm/eth_accounts` keyspace.
const ETH_ACCOUNTS_ROOT: &str = "/evm/eth_accounts";

/// Name of the `/evm/eth_accounts` keyspace, holding the EVM runtime's
/// account state.
pub const ETH_ACCOUNTS_KEYSPACE_NAME: Name = Name::from_static(ETH_ACCOUNTS_ROOT);

/// [`ETH_ACCOUNTS_KEYSPACE_NAME`] as a path, for the raw copies and moves of
/// the `/tmp` mirror.
pub const ETH_ACCOUNTS_ROOT_PATH: RefPath =
    RefPath::assert_from(ETH_ACCOUNTS_ROOT.as_bytes());

/// Durable root of the `/tez/tez_accounts` keyspace.
const TEZ_ACCOUNTS_ROOT: &str = "/tez/tez_accounts";

/// Name of the `/tez/tez_accounts` keyspace, which holds the account state of
/// the Michelson runtime.
pub const TEZ_ACCOUNTS_KEYSPACE_NAME: Name = Name::from_static(TEZ_ACCOUNTS_ROOT);

/// The durable path of [`TEZ_ACCOUNTS_KEYSPACE_NAME`].
pub const TEZ_ACCOUNTS_ROOT_PATH: RefPath =
    RefPath::assert_from(TEZ_ACCOUNTS_ROOT.as_bytes());

/// Durable root of the `/evm/world_state` keyspace.
const EVM_WORLD_STATE_ROOT: &str = "/evm/world_state";

/// Name of the `/evm/world_state` keyspace, which holds the chain-level state
/// of the EVM runtime.
pub const EVM_WORLD_STATE_KEYSPACE_NAME: Name = Name::from_static(EVM_WORLD_STATE_ROOT);

/// The durable path of the `/evm/world_state` root.
pub const EVM_WORLD_STATE_ROOT_PATH: RefPath =
    RefPath::assert_from(EVM_WORLD_STATE_ROOT.as_bytes());

/// Durable root of the `/tez/world_state` keyspace.
const TEZ_WORLD_STATE_ROOT: &str = "/tez/world_state";

/// Name of the `/tez/world_state` keyspace, which holds the chain-level state
/// of the Michelson runtime.
pub const TEZ_WORLD_STATE_KEYSPACE_NAME: Name = Name::from_static(TEZ_WORLD_STATE_ROOT);

/// The durable path of the `/tez/world_state` root.
pub const TEZ_WORLD_STATE_ROOT_PATH: RefPath =
    RefPath::assert_from(TEZ_WORLD_STATE_ROOT.as_bytes());

/// Durable root of the `/common_world_state` keyspace.
const COMMON_WORLD_STATE_ROOT: &str = "/common_world_state";

/// Name of the `/common_world_state` keyspace, which holds the chain-level
/// state that the runtimes share.
pub const COMMON_WORLD_STATE_KEYSPACE_NAME: Name =
    Name::from_static(COMMON_WORLD_STATE_ROOT);

/// The durable path of the `/common_world_state` root.
pub const COMMON_WORLD_STATE_ROOT_PATH: RefPath =
    RefPath::assert_from(COMMON_WORLD_STATE_ROOT.as_bytes());

/// Durable root of the big-map keyspaces, one per map: `/tez/big_maps/{id}`.
const BIG_MAPS_ROOT: &str = "/tez/big_maps";

/// The durable path of `/tez/big_maps`, under which each big map has its keyspace.
pub const BIG_MAPS_ROOT_PATH: RefPath = RefPath::assert_from(BIG_MAPS_ROOT.as_bytes());

/// The id of a big map, which names its keyspace `/tez/big_maps/{id}`, in
/// decimal: negative for a temporary map.
///
/// Why an `i64`, when a Michelson big-map id is an unbounded integer:
///
/// - Every id the kernel allocates fits. Permanent ids count up from 0 and
///   temporary ids count down from -1, by one per new map. They will never
///   reach the bounds of an `i64`.
/// - An id outside the `i64` range, e.g. written by a user as an `int`
///   literal, cannot be the id of an existing map. Rejecting it is correct:
///   the caller reports the map as not found.
/// - The decimal form of an `i64` is only digits, after an optional `-`, so
///   the keyspace name always stays under `/tez/big_maps`.
/// - An `i64` is `Copy`, and needs no heap allocation.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub struct BigMapKeyspaceId(pub i64);

impl fmt::Display for BigMapKeyspaceId {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}", self.0)
    }
}

/// Why a big map cannot be accessed.
#[derive(Debug, PartialEq, Eq, thiserror::Error)]
pub enum BigMapError {
    #[error("big map keyspace loader error: {0}")]
    Loader(#[from] KeySpaceLoaderError),
    #[error("cannot record the big maps loaded: {0}")]
    Record(#[from] KeySpaceError),
    #[error("the record of the big maps loaded is malformed")]
    MalformedRecord,
}

/// The key, in the `/tez/world_state` of a safe copy, of the record of the
/// big maps it loaded: their ids one after the other, each on
/// [`RECORD_ENTRY_SIZE`] bytes, big-endian. No state hash covers
/// `/tez/world_state`, and the Michelson savepoints do not back it up.
const LOADED_BIG_MAPS: Key = Key::from_static(b"/loaded_big_maps");

/// The size of an id in the record of the big maps loaded.
const RECORD_ENTRY_SIZE: usize = std::mem::size_of::<i64>();

/// The ids in the record of the big maps loaded, in `tez_world_state`.
///
/// Errors with [`BigMapError::MalformedRecord`] if the last entry is cut
/// short.
fn read_record(
    tez_world_state: &impl KeySpace,
) -> Result<BTreeSet<BigMapKeyspaceId>, BigMapError> {
    let Some(record) = tez_world_state.get(&LOADED_BIG_MAPS) else {
        return Ok(BTreeSet::new());
    };
    let entries = record.chunks_exact(RECORD_ENTRY_SIZE);
    if !entries.remainder().is_empty() {
        return Err(BigMapError::MalformedRecord);
    }
    Ok(entries
        .map(|entry| {
            let mut bytes = [0; RECORD_ENTRY_SIZE];
            bytes.copy_from_slice(entry);
            BigMapKeyspaceId(i64::from_be_bytes(bytes))
        })
        .collect())
}

/// Appends `id` to the record of the big maps loaded, in `tez_world_state`,
/// unless the record holds it.
///
/// Errors as [`read_record`], or with [`BigMapError::Record`] if the record
/// cannot be written.
fn record_loaded(
    tez_world_state: &mut impl KeySpace,
    id: &BigMapKeyspaceId,
) -> Result<(), BigMapError> {
    if read_record(tez_world_state)?.contains(id) {
        return Ok(());
    }
    let end = tez_world_state.value_length(&LOADED_BIG_MAPS).unwrap_or(0);
    tez_world_state.write(&LOADED_BIG_MAPS, end, id.0.to_be_bytes())?;
    Ok(())
}

/// The name of the keyspace of big map `id` in a handle with `prefix`.
///
/// Errors with [`KeySpaceLoaderError::InvalidName`] if it exceeds the name
/// size limit.
fn big_map_name(
    prefix: Option<&OwnedPath>,
    id: &BigMapKeyspaceId,
) -> Result<Name, KeySpaceLoaderError> {
    let name = match prefix {
        None => format!("{BIG_MAPS_ROOT}/{id}"),
        Some(prefix) => format!("{prefix}{BIG_MAPS_ROOT}/{id}"),
    };
    Ok(Name::try_from(name)?)
}

/// Where a safe copy fills a big map it loads: the maps of the handle it
/// copies.
trait BigMapSource<Host: KeySpaceLoader> {
    /// Big map `id`, loaded from `host` if it was not, and filled from the
    /// handle this one copies, if any.
    fn source(
        &mut self,
        host: &mut Host,
        id: &BigMapKeyspaceId,
    ) -> Result<&Host::KeySpace, KeySpaceLoaderError>;
}

/// What a big map holds when a handle loads it.
#[derive(Clone, Copy)]
enum Fill {
    /// What the map of the handle copied holds, for a safe copy, or what is
    /// in storage otherwise.
    FromParent,
    /// What is in storage, for a map about to be overwritten: nothing, for a
    /// safe copy, as [`RuntimeKeyspaces::start_safe`] deletes what is under
    /// its prefix. Only while no savepoint is open: the backup a map takes
    /// when it is loaded under open savepoints must hold what it held at
    /// each of them, so it is filled from the handle copied then.
    AsStored,
}

/// A big map a handle loaded, and the backups of its savepoints.
///
/// The map follows the savepoints the Michelson journal opens on the handle:
/// while `height > 0` of them are open, its snapshot holds `height - shared`
/// backups, and its oldest one stands for the `shared + 1` oldest savepoints.
/// A map loaded while savepoints are open was not written since any of them,
/// so the one backup it takes at load holds what it held at each. Every
/// later savepoint backs it up on its own.
struct LoadedMap<KS: KeySpace> {
    keyspace: KS,
    snapshot: Snapshot<KS>,
    shared: usize,
    /// Whether the record of the handle holds the map, or the handle has no
    /// record: it has no prefix. A safe copy records a map on the first
    /// access of its own, not when it loads it to fill a copy of itself.
    recorded: bool,
}

impl<KS: KeySpace> LoadedMap<KS> {
    /// Appends the map, `id`, to the record in `tez_world_state` if it is not
    /// recorded yet.
    ///
    /// Errors as [`record_loaded`], recording nothing.
    fn record(
        &mut self,
        tez_world_state: &mut KS,
        id: &BigMapKeyspaceId,
    ) -> Result<(), BigMapError> {
        if !self.recorded {
            record_loaded(tez_world_state, id)?;
            self.recorded = true;
        }
        Ok(())
    }

    /// Releases the backups standing only for savepoints above the `height`
    /// oldest of the handle, keeping the live writes.
    fn release_to(&mut self, height: usize) -> Result<(), SnapshotError> {
        let shared = self.shared.min(height.saturating_sub(1));
        self.snapshot.release_to(height - shared)?;
        self.shared = shared;
        Ok(())
    }

    /// Restores the map from the top savepoint of the handle, at `height`, and
    /// releases it. The oldest backup is kept while it still stands for a
    /// savepoint below.
    fn rollback(&mut self, height: usize) -> Result<(), SnapshotError> {
        if self.snapshot.len() == 1 && height > 1 {
            self.snapshot.restore_top(&mut self.keyspace)?;
            self.shared = height - 2;
        } else {
            self.snapshot.rollback(&mut self.keyspace)?;
        }
        Ok(())
    }
}

/// The big maps a handle loaded, by id.
struct BigMaps<'host, Host: KeySpaceLoader> {
    /// The prefix of the handle, which starts the names of its maps.
    prefix: Option<OwnedPath>,
    loaded: BTreeMap<BigMapKeyspaceId, LoadedMap<Host::KeySpace>>,
    /// The maps of the handle this one copies, for a safe copy.
    parent: Option<&'host mut (dyn BigMapSource<Host> + 'host)>,
    /// The savepoints open on the handle: as many as its snapshot of
    /// `/tez/tez_accounts` holds.
    height: usize,
}

/// Loads big map `id` from `host`, for a handle with `prefix` and `height`
/// savepoints open, which copies `parent`, filled as `fill` says.
///
/// Errors with the loader's error, or with the one of `parent` when it loads
/// the map: nothing is loaded then.
fn load_map<Host: KeySpaceLoader>(
    host: &mut Host,
    prefix: Option<&OwnedPath>,
    parent: Option<&mut (dyn BigMapSource<Host> + '_)>,
    height: usize,
    id: &BigMapKeyspaceId,
    fill: Fill,
) -> Result<LoadedMap<Host::KeySpace>, KeySpaceLoaderError> {
    let mut keyspace = host.load_or_create(big_map_name(prefix, id)?)?;
    let fill_from = match fill {
        Fill::AsStored if height == 0 => None,
        Fill::AsStored | Fill::FromParent => parent,
    };
    if let Some(parent) = fill_from {
        keyspace.copy_from(parent.source(host, id)?);
    }
    let mut snapshot = Snapshot::new();
    if height > 0 {
        snapshot.savepoint(host, &keyspace)?;
    }
    Ok(LoadedMap {
        keyspace,
        snapshot,
        shared: height.saturating_sub(1),
        recorded: prefix.is_none(),
    })
}

impl<Host: KeySpaceLoader> BigMaps<'_, Host> {
    /// Big map `id`, loaded from `host` and filled as `fill` says on first
    /// access.
    ///
    /// Errors as [`load_map`].
    fn get_or_load(
        &mut self,
        host: &mut Host,
        id: &BigMapKeyspaceId,
        fill: Fill,
    ) -> Result<&mut LoadedMap<Host::KeySpace>, KeySpaceLoaderError> {
        match self.loaded.entry(*id) {
            Entry::Occupied(entry) => Ok(entry.into_mut()),
            Entry::Vacant(entry) => Ok(entry.insert(load_map(
                host,
                self.prefix.as_ref(),
                self.parent.as_deref_mut(),
                self.height,
                id,
                fill,
            )?)),
        }
    }

    /// Big map `id`, taken out of the maps loaded, or loaded from `host` as
    /// [`Self::get_or_load`] does if it was not. The caller puts it back in
    /// `loaded`.
    ///
    /// Errors as [`load_map`].
    fn take_or_load(
        &mut self,
        host: &mut Host,
        id: &BigMapKeyspaceId,
        fill: Fill,
    ) -> Result<LoadedMap<Host::KeySpace>, KeySpaceLoaderError> {
        match self.loaded.remove(id) {
            Some(map) => Ok(map),
            None => load_map(
                host,
                self.prefix.as_ref(),
                self.parent.as_deref_mut(),
                self.height,
                id,
                fill,
            ),
        }
    }

    /// Backs up every map loaded in a new savepoint.
    ///
    /// Fails with [`SnapshotError::Loader`] if a backup cannot be loaded: the
    /// backups taken are released, and no savepoint is opened.
    fn savepoint(&mut self, host: &mut Host) -> Result<(), SnapshotError> {
        for (backed_up, map) in self.loaded.values_mut().enumerate() {
            if let Err(err) = map.snapshot.savepoint(host, &map.keyspace) {
                for map in self.loaded.values_mut().take(backed_up) {
                    map.release_to(self.height)?;
                }
                return Err(err.into());
            }
        }
        self.height += 1;
        Ok(())
    }

    /// Releases the savepoints above the `height` oldest, keeping the live
    /// writes. Requires `height <= self.height`.
    fn release_to(&mut self, height: usize) -> Result<(), SnapshotError> {
        for map in self.loaded.values_mut() {
            map.release_to(height)?;
        }
        self.height = height;
        Ok(())
    }

    /// Restores every map loaded from the top savepoint, and releases it.
    /// Requires a savepoint open.
    fn rollback(&mut self) -> Result<(), SnapshotError> {
        for map in self.loaded.values_mut() {
            map.rollback(self.height)?;
        }
        self.height -= 1;
        Ok(())
    }

    /// Restores every map loaded from the top savepoint, keeping it.
    fn restore_top(&mut self) -> Result<(), SnapshotError> {
        for map in self.loaded.values_mut() {
            map.snapshot.restore_top(&mut map.keyspace)?;
        }
        Ok(())
    }

    /// Releases every savepoint, keeping the live writes.
    fn commit(&mut self) {
        for map in self.loaded.values_mut() {
            map.snapshot.commit();
            map.shared = 0;
        }
        self.height = 0;
    }
}

impl<Host: KeySpaceLoader> BigMapSource<Host> for BigMaps<'_, Host> {
    fn source(
        &mut self,
        host: &mut Host,
        id: &BigMapKeyspaceId,
    ) -> Result<&Host::KeySpace, KeySpaceLoaderError> {
        self.get_or_load(host, id, Fill::FromParent)
            .map(|map| &map.keyspace)
    }
}

/// Storage handle threaded through kernel execution.
///
/// The host is borrowed for `'host`: its owner keeps it, and gets it back
/// once the handle is gone. A handle built by [`Self::init`] has no prefix;
/// a safe copy has `/tmp` and the prefix of the handle it copies.
pub struct RuntimeKeyspaces<'host, Host: KeySpaceLoader> {
    host: RawHost<&'host mut Host>,
    keyspaces: Keyspaces<Host::KeySpace>,
    big_maps: BigMaps<'host, Host>,
    /// The snapshot of `/tez/tez_accounts`, on which the Michelson journal
    /// opens, releases and rolls back the savepoints of its checkpoints,
    /// together with the ones of the big maps loaded.
    tez_accounts_snapshot: Snapshot<Host::KeySpace>,
}

impl<'host, Host: KeySpaceLoader> RuntimeKeyspaces<'host, Host> {
    /// The `/evm/eth_accounts` keyspace.
    pub fn eth_accounts(&self) -> &Host::KeySpace {
        &self.keyspaces.eth_accounts
    }

    /// The `/evm/eth_accounts` keyspace, for the writers.
    pub fn eth_accounts_mut(&mut self) -> &mut Host::KeySpace {
        &mut self.keyspaces.eth_accounts
    }

    /// Returns the `/tez/tez_accounts` keyspace.
    pub fn tez_accounts(&self) -> &Host::KeySpace {
        &self.keyspaces.tez_accounts
    }

    /// Returns the `/tez/tez_accounts` keyspace for writing.
    pub fn tez_accounts_mut(&mut self) -> &mut Host::KeySpace {
        &mut self.keyspaces.tez_accounts
    }

    /// The keyspace of big map `id`, `/tez/big_maps/{id}`, loaded on first
    /// access. In a safe copy, it then holds what the map of the handle
    /// copied holds.
    ///
    /// In a safe copy, its id is appended to the record of the maps the copy
    /// loaded on the first access.
    ///
    /// Errors with [`BigMapError::Loader`]: a name the loader cannot accept,
    /// or a map already held elsewhere. Errors with [`BigMapError::Record`]
    /// or [`BigMapError::MalformedRecord`] if the map cannot be recorded: it
    /// is loaded then, and the next access records it.
    pub fn big_map(
        &mut self,
        id: &BigMapKeyspaceId,
    ) -> Result<&Host::KeySpace, BigMapError> {
        self.big_map_mut(id).map(|keyspace| &*keyspace)
    }

    /// The keyspace of big map `id`, for the writers. See [`Self::big_map`].
    pub fn big_map_mut(
        &mut self,
        id: &BigMapKeyspaceId,
    ) -> Result<&mut Host::KeySpace, BigMapError> {
        let map = self
            .big_maps
            .get_or_load(self.host.host, id, Fill::FromParent)?;
        map.record(&mut self.keyspaces.tez_world_state, id)?;
        Ok(&mut map.keyspace)
    }

    /// Overwrites big map `to` with a copy of big map `from`. No-op if they
    /// are the same map. In a safe copy, both are recorded as
    /// [`Self::big_map`] does, `to` once it holds the copy.
    ///
    /// Errors with [`BigMapError::Loader`], as [`Self::big_map`], writing
    /// nothing. Errors with [`BigMapError::Record`] or
    /// [`BigMapError::MalformedRecord`] after the copy, if a map cannot be
    /// recorded.
    pub fn big_map_copy(
        &mut self,
        from: &BigMapKeyspaceId,
        to: &BigMapKeyspaceId,
    ) -> Result<(), BigMapError> {
        if from == to {
            return Ok(());
        }
        let was_loaded = self.big_maps.loaded.contains_key(to);
        // `to` is overwritten: the handle copied need not fill it.
        let mut target =
            self.big_maps
                .take_or_load(self.host.host, to, Fill::AsStored)?;
        let source =
            match self
                .big_maps
                .get_or_load(self.host.host, from, Fill::FromParent)
            {
                Ok(source) => source,
                Err(err) => {
                    // A target loaded here was not filled: it is not kept, so
                    // that a later access fills it.
                    if was_loaded {
                        self.big_maps.loaded.insert(*to, target);
                    }
                    return Err(err.into());
                }
            };
        target.keyspace.copy_from(&source.keyspace);
        let recorded = source.record(&mut self.keyspaces.tez_world_state, from);
        let target = self.big_maps.loaded.entry(*to).or_insert(target);
        recorded?;
        target.record(&mut self.keyspaces.tez_world_state, to)
    }

    /// Releases every Michelson savepoint: deletes the backups the snapshots
    /// of `/tez/tez_accounts` and of the big maps loaded still hold, keeping
    /// the live writes. The next savepoint starts the stacks again at index 0.
    ///
    /// Reserved for the Michelson journal, as [`Self::michelson_savepoint`].
    pub fn michelson_release_all(&mut self) {
        self.tez_accounts_snapshot.commit();
        self.big_maps.commit();
    }

    /// The snapshot of `/tez/tez_accounts`: it holds one backup per Michelson
    /// savepoint open.
    pub fn michelson_snapshot(&self) -> &Snapshot<Host::KeySpace> {
        &self.tez_accounts_snapshot
    }

    /// Opens a Michelson savepoint: backs up `/tez/tez_accounts` and the big
    /// maps loaded, loading the backups through the host the keyspaces were
    /// loaded from. A big map loaded later, while the savepoint is still
    /// open, is backed up as it is loaded.
    ///
    /// Fails with [`SnapshotError::Loader`], and opens no savepoint, when the
    /// host cannot load a backup keyspace, e.g. when its name exceeds the
    /// keyspace name size limit.
    ///
    /// Reserved for the Michelson journal, like the other functions that open,
    /// release or roll back the Michelson savepoints: the journal counts the
    /// savepoints open across the snapshots it drives, and derives its
    /// checkpoint indices and frame watermarks from that count. A savepoint
    /// opened, released or rolled back here by anything else leaves the count
    /// wrong.
    // TODO: L2-2253
    // Keep the count with the snapshot, so that nothing has to be in sync.
    pub fn michelson_savepoint(&mut self) -> Result<(), SnapshotError> {
        let height = self.tez_accounts_snapshot.len();
        self.tez_accounts_snapshot
            .savepoint(self.host.host, &self.keyspaces.tez_accounts)?;
        if let Err(err) = self.big_maps.savepoint(self.host.host) {
            self.tez_accounts_snapshot.release_to(height)?;
            return Err(err);
        }
        Ok(())
    }

    /// Releases the Michelson savepoints above the `height` oldest, keeping
    /// the live writes.
    ///
    /// Fails with [`SnapshotError::ReleaseAboveHeight`], and releases
    /// nothing, when fewer than `height` savepoints are open.
    ///
    /// Reserved for the Michelson journal, as [`Self::michelson_savepoint`].
    pub fn michelson_release_to(&mut self, height: usize) -> Result<(), SnapshotError> {
        self.tez_accounts_snapshot.release_to(height)?;
        self.big_maps.release_to(height)
    }

    /// Restores `/tez/tez_accounts` and the big maps loaded from the top
    /// Michelson savepoint, and releases it.
    ///
    /// Fails with [`SnapshotError::NoSavepoint`], and leaves the keyspaces
    /// unchanged, when no savepoint is open.
    ///
    /// Reserved for the Michelson journal, as [`Self::michelson_savepoint`].
    pub fn michelson_rollback(&mut self) -> Result<(), SnapshotError> {
        self.tez_accounts_snapshot
            .rollback(&mut self.keyspaces.tez_accounts)?;
        self.big_maps.rollback()
    }

    /// Restores `/tez/tez_accounts` and the big maps loaded from the top
    /// Michelson savepoint, keeping it for a later restore.
    ///
    /// Fails with [`SnapshotError::NoSavepoint`], and leaves the keyspaces
    /// unchanged, when no savepoint is open.
    ///
    /// Reserved for the Michelson journal, as [`Self::michelson_savepoint`].
    pub fn michelson_restore_top(&mut self) -> Result<(), SnapshotError> {
        self.tez_accounts_snapshot
            .restore_top(&mut self.keyspaces.tez_accounts)?;
        self.big_maps.restore_top()
    }

    /// Returns the `/evm/world_state` keyspace.
    pub fn evm_world_state(&self) -> &Host::KeySpace {
        &self.keyspaces.evm_world_state
    }

    /// Returns the `/evm/world_state` keyspace for writing.
    pub fn evm_world_state_mut(&mut self) -> &mut Host::KeySpace {
        &mut self.keyspaces.evm_world_state
    }

    /// Returns the `/tez/world_state` keyspace.
    pub fn tez_world_state(&self) -> &Host::KeySpace {
        &self.keyspaces.tez_world_state
    }

    /// Returns the `/tez/world_state` keyspace for writing.
    pub fn tez_world_state_mut(&mut self) -> &mut Host::KeySpace {
        &mut self.keyspaces.tez_world_state
    }

    /// Returns the `/common_world_state` keyspace.
    pub fn common_world_state(&self) -> &Host::KeySpace {
        &self.keyspaces.common_world_state
    }

    /// Returns the `/common_world_state` keyspace for writing.
    pub fn common_world_state_mut(&mut self) -> &mut Host::KeySpace {
        &mut self.keyspaces.common_world_state
    }

    /// The host, for the durable accesses that have no keyspace yet.
    pub fn host(&self) -> &RawHost<&'host mut Host> {
        &self.host
    }

    /// The host, for the durable accesses that have no keyspace yet.
    pub fn host_mut(&mut self) -> &mut RawHost<&'host mut Host> {
        &mut self.host
    }

    /// Drops the handle and gives the host back.
    pub fn into_host(self) -> &'host mut Host {
        self.host.host
    }

    /// Loads the keyspaces from `host`.
    ///
    /// Errors with the loader's error: a keyspace already held elsewhere, or
    /// a name the loader cannot accept.
    pub fn init(host: &'host mut Host) -> Result<Self, KeySpaceLoaderError> {
        let keyspaces = Keyspaces::load(|name| host.load_or_create(name))?;
        Ok(Self {
            host: RawHost { host, prefix: None },
            keyspaces,
            big_maps: BigMaps {
                prefix: None,
                loaded: BTreeMap::new(),
                parent: None,
                height: 0,
            },
            tez_accounts_snapshot: Snapshot::new(),
        })
    }

    /// The prefix of a safe copy of `self`: `/tmp` and `self`'s prefix.
    ///
    /// Errors with [`RuntimeError::PathNotFound`] if it exceeds the path size
    /// limit.
    fn copy_prefix(&self) -> Result<OwnedPath, RuntimeError> {
        match &self.host.prefix {
            None => Ok(OwnedPath::from(TMP_PATH)),
            Some(prefix) => {
                concat(&TMP_PATH, prefix).map_err(|_| RuntimeError::PathNotFound)
            }
        }
    }

    /// Loads the keyspaces of a safe copy of `self`, named after
    /// [`Self::copy_prefix`], with that prefix.
    fn load_copy(
        &mut self,
    ) -> Result<(Keyspaces<Host::KeySpace>, OwnedPath), SafeCopyError> {
        let prefix = self.copy_prefix()?;
        let host = &mut *self.host.host;
        let keyspaces = Keyspaces::load(|name| {
            host.load_or_create(Name::try_from(format!("{prefix}{name}"))?)
        })?;
        Ok((keyspaces, prefix))
    }

    /// The safe copy of `self` over `keyspaces`, under `prefix`.
    fn copy_over(
        &mut self,
        keyspaces: Keyspaces<Host::KeySpace>,
        prefix: OwnedPath,
    ) -> RuntimeKeyspaces<'_, Host> {
        RuntimeKeyspaces {
            host: RawHost {
                host: &mut *self.host.host,
                prefix: Some(prefix.clone()),
            },
            keyspaces,
            big_maps: BigMaps {
                prefix: Some(prefix),
                loaded: BTreeMap::new(),
                parent: Some(&mut self.big_maps),
                height: 0,
            },
            tez_accounts_snapshot: Snapshot::new(),
        }
    }

    /// Errors with [`SafeCopyError::SavepointsOpen`] if a savepoint of
    /// `/tez/tez_accounts` is open.
    fn check_no_savepoint(&self) -> Result<(), SafeCopyError> {
        match self.tez_accounts_snapshot.len() {
            0 => Ok(()),
            open => Err(SafeCopyError::SavepointsOpen(open)),
        }
    }

    /// The keyspaces of a safe copy, and the big maps it loaded, ending its
    /// borrow of the handle it copies, for [`Self::promote_from`].
    ///
    /// Errors with [`SafeCopyError::SavepointsOpen`] if a savepoint of
    /// `/tez/tez_accounts` is open: the copy is dropped with its savepoints.
    pub fn into_keyspaces(self) -> Result<CopyKeyspaces<Host::KeySpace>, SafeCopyError> {
        self.check_no_savepoint()?;
        Ok(CopyKeyspaces {
            keyspaces: self.keyspaces,
            big_maps: self
                .big_maps
                .loaded
                .into_iter()
                .map(|(id, map)| (id, map.keyspace))
                .collect(),
        })
    }
}

impl<Host: KeySpaceLoader + StorageV1> RuntimeKeyspaces<'_, Host> {
    /// A safe copy of `self`, with no side effect on it: loads the keyspaces
    /// under `/tmp` and `self`'s prefix, deletes what an earlier copy left
    /// there, then copies `self`'s keyspaces into them. The big maps are not
    /// copied yet: the copy loads each one on first access, and fills it from
    /// `self`'s, which `self` loads if it has not yet. The copy's snapshot
    /// of `/tez/tez_accounts` holds no savepoint, and `self`'s cannot be
    /// reached until the copy is gone.
    ///
    /// The copy inherits the record of the big maps loaded of `self`, if
    /// `self` is a safe copy, and appends to it: promoting the copy loses no
    /// entry. A copy of a handle with no prefix starts with no record.
    ///
    /// The copy must be closed by [`Self::into_keyspaces`] and
    /// [`Self::promote_from`], or by [`Self::revert_safe`], once its
    /// savepoints are released through the journal.
    ///
    /// Errors with [`SafeCopyError::Loader`], writing nothing, or with
    /// [`SafeCopyError::Storage`] if the deletion fails.
    pub fn start_safe(&mut self) -> Result<RuntimeKeyspaces<'_, Host>, SafeCopyError> {
        let (mut keyspaces, prefix) = self.load_copy()?;
        delete_if_present(self.host.host, &prefix)?;
        keyspaces.zip_mut(&mut self.keyspaces, |copy, keyspace| {
            copy.copy_from(keyspace)
        });
        if self.host.prefix.is_none() {
            keyspaces.tez_world_state.delete(&LOADED_BIG_MAPS);
        }
        Ok(self.copy_over(keyspaces, prefix))
    }

    /// The safe copy of `self` that a dropped handle left, e.g. on a kernel
    /// reboot, without deleting or copying anything. Closed as the copy of
    /// [`Self::start_safe`] is.
    ///
    /// The big maps in the record of the copy are loaded again, as stored
    /// under its prefix: they are not filled from `self`'s again. A nested
    /// copy inherits the record of the copy it copies, which names maps it
    /// may not have loaded: the kernel only resumes a copy of a handle with
    /// no prefix, as it only reboots between transactions.
    ///
    /// Errors with [`SafeCopyError::NoCopy`] if nothing is under the prefix
    /// of a safe copy of `self`, e.g. no copy was started or it was closed:
    /// promoting empty keyspaces would clear `self`'s. Errors with
    /// [`SafeCopyError::BigMap`] if the record is malformed, or with
    /// [`SafeCopyError::Loader`] or [`SafeCopyError::Storage`].
    pub fn resume_safe(&mut self) -> Result<RuntimeKeyspaces<'_, Host>, SafeCopyError> {
        let prefix = self.copy_prefix()?;
        if self.host.host.store_has(&prefix)?.is_none() {
            return Err(SafeCopyError::NoCopy);
        }
        let (keyspaces, prefix) = self.load_copy()?;
        let mut loaded = BTreeMap::new();
        for id in read_record(&keyspaces.tez_world_state)? {
            let map =
                load_map(self.host.host, Some(&prefix), None, 0, &id, Fill::AsStored)?;
            loaded.insert(
                id,
                LoadedMap {
                    recorded: true,
                    ..map
                },
            );
        }
        let mut copy = self.copy_over(keyspaces, prefix);
        copy.big_maps.loaded = loaded;
        Ok(copy)
    }

    /// Moves `keyspaces` over `self`'s, and each big map they hold over
    /// `self`'s map of the same id, then deletes what is left under the
    /// prefix of a safe copy of `self`: what the copy wrote outside its
    /// keyspaces.
    ///
    /// The record of the big maps loaded comes with the copy's
    /// `/tez/world_state`: if `self` has no prefix, it is deleted first, and
    /// otherwise the maps promoted are appended to it.
    ///
    /// `keyspaces` may come from any safe copy, not strictly only from a
    /// direct copy of `self`. The big maps loaded by the copies in between,
    /// and not by the one `keyspaces` come from, are then not promoted.
    ///
    /// Errors with [`SafeCopyError::Loader`] if `self` cannot load one of the
    /// big maps, moving nothing. Errors with [`SafeCopyError::BigMap`] if a
    /// map cannot be recorded, or with [`SafeCopyError::Storage`] if the
    /// deletion fails, the keyspaces having been moved.
    pub fn promote_from(
        &mut self,
        keyspaces: CopyKeyspaces<Host::KeySpace>,
    ) -> Result<(), SafeCopyError> {
        let prefix = self.copy_prefix()?;
        let CopyKeyspaces {
            mut keyspaces,
            big_maps,
        } = keyspaces;
        // Load every map first, so that a loader error moves nothing. A map
        // `self` has not loaded need not be filled: it is overwritten.
        for id in big_maps.keys() {
            self.big_maps
                .get_or_load(self.host.host, id, Fill::AsStored)?;
        }
        if self.host.prefix.is_none() {
            keyspaces.tez_world_state.delete(&LOADED_BIG_MAPS);
        }
        self.keyspaces
            .zip_mut(&mut keyspaces, |keyspace, copy| keyspace.move_from(copy));
        drop(keyspaces);
        let mut recorded = Ok(());
        for (id, mut copy) in big_maps {
            // Loaded above: this finds it, and cannot fail.
            let map = self
                .big_maps
                .get_or_load(self.host.host, &id, Fill::AsStored)?;
            map.keyspace.move_from(&mut copy);
            if recorded.is_ok() {
                recorded = map.record(&mut self.keyspaces.tez_world_state, &id);
            }
        }
        delete_if_present(self.host.host, &prefix)?;
        Ok(recorded?)
    }

    /// Clears the keyspaces of a safe copy and the big maps it loaded, and
    /// deletes what is left under its prefix.
    ///
    /// Errors with [`SafeCopyError::SavepointsOpen`] if a savepoint of
    /// `/tez/tez_accounts` is open, or with [`SafeCopyError::NotACopy`] if
    /// `self` has no prefix: the handle is dropped and nothing is cleared or
    /// deleted. Errors with [`SafeCopyError::Storage`] if the deletion fails.
    pub fn revert_safe(mut self) -> Result<(), SafeCopyError> {
        self.check_no_savepoint()?;
        let Some(prefix) = self.host.prefix.take() else {
            return Err(SafeCopyError::NotACopy);
        };
        self.keyspaces.for_each_mut(|copy| copy.clear());
        self.big_maps
            .loaded
            .values_mut()
            .for_each(|copy| copy.keyspace.clear());
        drop(self.keyspaces);
        drop(self.big_maps);
        delete_if_present(self.host.host, &prefix)?;
        Ok(())
    }
}

/// Why a safe copy cannot be started, resumed, promoted or reverted.
#[derive(Debug, PartialEq, Eq, thiserror::Error)]
pub enum SafeCopyError {
    #[error("safe copy keyspace loader error: {0}")]
    Loader(#[from] KeySpaceLoaderError),
    #[error("safe copy storage error: {0}")]
    Storage(#[from] RuntimeError),
    #[error("safe copy closed with {0} savepoints open")]
    SavepointsOpen(usize),
    #[error("reverted handle is not a safe copy")]
    NotACopy,
    #[error("no safe copy to resume")]
    NoCopy,
    #[error("safe copy big map error: {0}")]
    BigMap(#[from] BigMapError),
}

/// Deletes `path` from `host`, if present.
fn delete_if_present(
    host: &mut impl StorageV1,
    path: &OwnedPath,
) -> Result<(), RuntimeError> {
    if host.store_has(path)?.is_none() {
        return Ok(());
    }
    host.store_delete(path)
}

/// The keyspaces of a safe copy, and the big maps it loaded, by id, for
/// [`RuntimeKeyspaces::promote_from`].
pub struct CopyKeyspaces<KS> {
    keyspaces: Keyspaces<KS>,
    big_maps: BTreeMap<BigMapKeyspaceId, KS>,
}

/// The runtime keyspaces.
struct Keyspaces<KS> {
    eth_accounts: KS,
    tez_accounts: KS,
    evm_world_state: KS,
    tez_world_state: KS,
    common_world_state: KS,
}

impl<KS> Keyspaces<KS> {
    /// Loads each keyspace with `load`, by its name.
    fn load<E>(mut load: impl FnMut(Name) -> Result<KS, E>) -> Result<Self, E> {
        Ok(Self {
            eth_accounts: load(ETH_ACCOUNTS_KEYSPACE_NAME)?,
            tez_accounts: load(TEZ_ACCOUNTS_KEYSPACE_NAME)?,
            evm_world_state: load(EVM_WORLD_STATE_KEYSPACE_NAME)?,
            tez_world_state: load(TEZ_WORLD_STATE_KEYSPACE_NAME)?,
            common_world_state: load(COMMON_WORLD_STATE_KEYSPACE_NAME)?,
        })
    }

    /// Gives each keyspace to `f`.
    fn for_each_mut(&mut self, mut f: impl FnMut(&mut KS)) {
        f(&mut self.eth_accounts);
        f(&mut self.tez_accounts);
        f(&mut self.evm_world_state);
        f(&mut self.tez_world_state);
        f(&mut self.common_world_state);
    }

    /// Gives each keyspace to `f` with the same keyspace of `other`.
    fn zip_mut(&mut self, other: &mut Self, mut f: impl FnMut(&mut KS, &mut KS)) {
        f(&mut self.eth_accounts, &mut other.eth_accounts);
        f(&mut self.tez_accounts, &mut other.tez_accounts);
        f(&mut self.evm_world_state, &mut other.evm_world_state);
        f(&mut self.tez_world_state, &mut other.tez_world_state);
        f(&mut self.common_world_state, &mut other.common_world_state);
    }
}

/// The handle over a borrowed [`MockKernelHost`], for the tests.
pub type MockRuntimeKeyspaces<'host> = RuntimeKeyspaces<'host, MockKernelHost>;

/// The keyspaces the kernel holds from the inbox to the blueprint, before
/// block production: `/base`, `/tez/world_state` and `/evm/world_state`.
///
/// The handles address the durable roots, not the `/tmp` mirror of a block.
/// The kernel does not write through the world states while a mirror is
/// active, and calls [`Self::into_base`] before it loads a
/// [`RuntimeKeyspaces`] on the same host, which holds the world states again.
pub struct BlueprintKeyspaces<KS> {
    base: KS,
    tez_world_state: KS,
    evm_world_state: KS,
}

impl<KS: KeySpace> BlueprintKeyspaces<KS> {
    /// Loads `/base`, `/tez/world_state` then `/evm/world_state` from `host`.
    ///
    /// Errors with the loader's error: a keyspace already held elsewhere, or
    /// a name the loader cannot accept.
    pub fn load<Host: KeySpaceLoader<KeySpace = KS>>(
        host: &mut Host,
    ) -> Result<Self, KeySpaceLoaderError> {
        let base = host.load_or_create(BASE_KEYSPACE_NAME)?;
        let tez_world_state = host.load_or_create(TEZ_WORLD_STATE_KEYSPACE_NAME)?;
        let evm_world_state = host.load_or_create(EVM_WORLD_STATE_KEYSPACE_NAME)?;
        Ok(Self {
            base,
            tez_world_state,
            evm_world_state,
        })
    }

    /// The `/base` keyspace.
    pub fn base(&self) -> &KS {
        &self.base
    }

    /// The `/base` keyspace, for the writers.
    pub fn base_mut(&mut self) -> &mut KS {
        &mut self.base
    }

    /// The `/tez/world_state` keyspace.
    pub fn tez_world_state(&self) -> &KS {
        &self.tez_world_state
    }

    /// The `/tez/world_state` keyspace, for the writers.
    pub fn tez_world_state_mut(&mut self) -> &mut KS {
        &mut self.tez_world_state
    }

    /// The `/evm/world_state` keyspace.
    pub fn evm_world_state(&self) -> &KS {
        &self.evm_world_state
    }

    /// The `/evm/world_state` keyspace, for the writers.
    pub fn evm_world_state_mut(&mut self) -> &mut KS {
        &mut self.evm_world_state
    }

    /// Keeps `/base` and drops the world states, so that a
    /// [`RuntimeKeyspaces::init`] on the same host can load them again.
    pub fn into_base(self) -> KS {
        self.base
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::safe_storage::{safe_path, SafeStorage};
    use tezos_smart_rollup_host::path::Path;
    use tezos_smart_rollup_keyspace::Key;

    const PROBE: Key = Key::from_static(b"/probe");

    #[test]
    fn init_loads_the_keyspaces_in_the_tmp_copy() {
        let mut host = MockKernelHost::default();
        let roots = [
            ETH_ACCOUNTS_ROOT_PATH,
            TEZ_ACCOUNTS_ROOT_PATH,
            EVM_WORLD_STATE_ROOT_PATH,
            TEZ_WORLD_STATE_ROOT_PATH,
            COMMON_WORLD_STATE_ROOT_PATH,
        ];
        // `start` copies the roots, so they have to exist.
        for root in &roots {
            host.store_write_all(root, b"root").unwrap();
        }
        let mut safe = SafeStorage::new(&mut host, roots.map(OwnedPath::from).to_vec());
        safe.start().unwrap();

        {
            let mut rk = RuntimeKeyspaces::init(&mut safe).unwrap();
            assert_eq!(
                rk.eth_accounts().name().to_string(),
                "/tmp/evm/eth_accounts"
            );
            assert_eq!(
                rk.tez_accounts().name().to_string(),
                "/tmp/tez/tez_accounts"
            );
            assert_eq!(
                rk.evm_world_state().name().to_string(),
                "/tmp/evm/world_state"
            );
            assert_eq!(
                rk.tez_world_state().name().to_string(),
                "/tmp/tez/world_state"
            );
            assert_eq!(
                rk.common_world_state().name().to_string(),
                "/tmp/common_world_state"
            );
            rk.eth_accounts_mut().set(&PROBE, b"inside").unwrap();
            rk.tez_accounts_mut().set(&PROBE, b"inside").unwrap();
            rk.evm_world_state_mut().set(&PROBE, b"inside").unwrap();
            rk.tez_world_state_mut().set(&PROBE, b"inside").unwrap();
            rk.common_world_state_mut().set(&PROBE, b"inside").unwrap();
        }
        let probe_paths = roots.map(|root| {
            OwnedPath::try_from([root.as_bytes(), PROBE.as_bytes()].concat()).unwrap()
        });
        for probe_path in &probe_paths {
            assert!(safe.host().store_has(probe_path).unwrap().is_none());
            assert_eq!(
                safe.host()
                    .store_read_all(&safe_path(probe_path).unwrap())
                    .unwrap(),
                b"inside"
            );
        }

        safe.promote().unwrap();
        for probe_path in &probe_paths {
            assert_eq!(safe.host().store_read_all(probe_path).unwrap(), b"inside");
        }
    }

    #[test]
    fn load_holds_the_live_roots_until_into_base() {
        let mut host = MockKernelHost::default();
        let mut bk = BlueprintKeyspaces::load(&mut host).unwrap();
        assert_eq!(bk.base().name().to_string(), "/base");
        assert_eq!(bk.tez_world_state().name().to_string(), "/tez/world_state");
        assert_eq!(bk.evm_world_state().name().to_string(), "/evm/world_state");
        bk.tez_world_state_mut().set(&PROBE, b"live").unwrap();
        assert_eq!(
            host.store_read_all(&RefPath::assert_from(b"/tez/world_state/probe"))
                .unwrap(),
            b"live"
        );
        bk.evm_world_state_mut().set(&PROBE, b"live").unwrap();
        assert_eq!(
            host.store_read_all(&RefPath::assert_from(b"/evm/world_state/probe"))
                .unwrap(),
            b"live"
        );
        // The world states are still held: they cannot be loaded again.
        for name in [TEZ_WORLD_STATE_KEYSPACE_NAME, EVM_WORLD_STATE_KEYSPACE_NAME] {
            assert!(matches!(
                host.load_or_create(name),
                Err(KeySpaceLoaderError::AlreadyLoaded)
            ));
        }
        let base = bk.into_base();
        let rk = RuntimeKeyspaces::init(&mut host).unwrap();
        assert_eq!(
            rk.tez_world_state().get(&PROBE).as_deref(),
            Some(&b"live"[..])
        );
        assert_eq!(
            rk.evm_world_state().get(&PROBE).as_deref(),
            Some(&b"live"[..])
        );
        assert_eq!(base.name().to_string(), "/base");
    }

    #[test]
    fn tez_accounts_snapshot_starts_empty() {
        let mut host = MockKernelHost::default();
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        assert_eq!(rk.michelson_snapshot().len(), 0);
        assert_eq!(rk.michelson_release_to(0), Ok(()));
        assert_eq!(
            rk.michelson_release_to(1),
            Err(SnapshotError::ReleaseAboveHeight { height: 1, len: 0 })
        );
        assert_eq!(rk.michelson_rollback(), Err(SnapshotError::NoSavepoint));
        assert_eq!(rk.michelson_restore_top(), Err(SnapshotError::NoSavepoint));
    }

    #[test]
    fn tez_accounts_snapshot_restores_and_commit_keeps_the_writes() {
        let mut host = MockKernelHost::default();
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        rk.tez_accounts_mut().set(&PROBE, b"v0").unwrap();
        rk.michelson_savepoint().unwrap();
        rk.tez_accounts_mut().set(&PROBE, b"v1").unwrap();
        rk.michelson_restore_top().unwrap();
        assert_eq!(rk.tez_accounts().get(&PROBE).as_deref(), Some(&b"v0"[..]));

        rk.tez_accounts_mut().set(&PROBE, b"v2").unwrap();
        rk.michelson_savepoint().unwrap();
        rk.tez_accounts_mut().set(&PROBE, b"v3").unwrap();
        rk.michelson_rollback().unwrap();
        assert_eq!(rk.tez_accounts().get(&PROBE).as_deref(), Some(&b"v2"[..]));
        assert_eq!(rk.michelson_snapshot().len(), 1);

        rk.tez_accounts_mut().set(&PROBE, b"v4").unwrap();
        rk.michelson_release_all();
        assert_eq!(rk.tez_accounts().get(&PROBE).as_deref(), Some(&b"v4"[..]));
        assert_eq!(rk.michelson_snapshot().len(), 0);
        // Releasing every savepoint dropped the backup still held.
        let backup = RefPath::assert_from(b"/__savepoint/0/tez/tez_accounts/probe");
        assert!(rk.host().store_has(&backup).unwrap().is_none());
        // And the stack starts again at index 0.
        rk.michelson_savepoint().unwrap();
        assert_eq!(rk.host().store_read_all(&backup).unwrap(), b"v4");
    }

    #[test]
    fn tez_accounts_savepoint_in_a_mirror_is_dropped_by_revert() {
        let mut host = MockKernelHost::default();
        // `start` copies the roots, so they have to exist.
        host.store_write_all(&TEZ_ACCOUNTS_ROOT_PATH, b"root")
            .unwrap();
        let mut safe =
            SafeStorage::new(&mut host, vec![OwnedPath::from(TEZ_ACCOUNTS_ROOT_PATH)]);
        safe.start().unwrap();

        let backup =
            RefPath::assert_from(b"/tmp/__savepoint/0/tmp/tez/tez_accounts/probe");
        {
            let mut rk = RuntimeKeyspaces::init(&mut safe).unwrap();
            rk.tez_accounts_mut().set(&PROBE, b"v0").unwrap();
            rk.michelson_savepoint().unwrap();
            // The backup is named after the mirrored root, and loaded through
            // the mirror: it lands under `/tmp`, and nowhere else.
            assert_eq!(
                rk.host().host.host().store_read_all(&backup).unwrap(),
                b"v0"
            );
            assert!(rk
                .host()
                .host
                .host()
                .store_has(&RefPath::assert_from(b"/__savepoint"))
                .unwrap()
                .is_none());
        }

        safe.revert().unwrap();
        assert!(safe.host().store_has(&backup).unwrap().is_none());
        assert!(safe.host().store_has(&TMP_PATH).unwrap().is_none());
    }

    // The safe-copy tests read keyspaces only through keyspace handles: under
    // the NDS backend, a keyspace is not at the durable path of its name.

    /// The number of runtime keyspaces.
    const KEYSPACES: usize = 5;

    const LIVE_NAMES: [&str; KEYSPACES] = [
        "/evm/eth_accounts",
        "/tez/tez_accounts",
        "/evm/world_state",
        "/tez/world_state",
        "/common_world_state",
    ];

    const TMP_NAMES: [&str; KEYSPACES] = [
        "/tmp/evm/eth_accounts",
        "/tmp/tez/tez_accounts",
        "/tmp/evm/world_state",
        "/tmp/tez/world_state",
        "/tmp/common_world_state",
    ];

    const TMP_TMP_NAMES: [&str; KEYSPACES] = [
        "/tmp/tmp/evm/eth_accounts",
        "/tmp/tmp/tez/tez_accounts",
        "/tmp/tmp/evm/world_state",
        "/tmp/tmp/tez/world_state",
        "/tmp/tmp/common_world_state",
    ];

    const NONE: [Option<Vec<u8>>; KEYSPACES] = [const { None }; KEYSPACES];

    /// The value at the probe of each keyspace of `names`, loaded on `loader`.
    fn probes_in(
        loader: &mut impl KeySpaceLoader,
        names: [&str; KEYSPACES],
    ) -> [Option<Vec<u8>>; KEYSPACES] {
        names.map(|name| {
            let keyspace = loader
                .load_or_create(Name::try_from(name.to_string()).unwrap())
                .unwrap();
            keyspace.get(&PROBE).map(|value| value.to_vec())
        })
    }

    /// A host whose keyspaces hold `before` at the probe.
    fn seeded_host() -> MockKernelHost {
        let mut host = MockKernelHost::default();
        set_probes(&mut RuntimeKeyspaces::init(&mut host).unwrap(), b"before");
        host
    }

    /// The name of each keyspace of `rk`.
    fn names<Host: KeySpaceLoader>(
        rk: &RuntimeKeyspaces<'_, Host>,
    ) -> [String; KEYSPACES] {
        [
            rk.eth_accounts().name().to_string(),
            rk.tez_accounts().name().to_string(),
            rk.evm_world_state().name().to_string(),
            rk.tez_world_state().name().to_string(),
            rk.common_world_state().name().to_string(),
        ]
    }

    /// Writes `value` at the probe of each keyspace of `rk`.
    fn set_probes<Host: KeySpaceLoader>(
        rk: &mut RuntimeKeyspaces<'_, Host>,
        value: &[u8],
    ) {
        rk.eth_accounts_mut().set(&PROBE, value).unwrap();
        rk.tez_accounts_mut().set(&PROBE, value).unwrap();
        rk.evm_world_state_mut().set(&PROBE, value).unwrap();
        rk.tez_world_state_mut().set(&PROBE, value).unwrap();
        rk.common_world_state_mut().set(&PROBE, value).unwrap();
    }

    /// The value at the probe of each keyspace of `rk`.
    fn get_probes<Host: KeySpaceLoader>(
        rk: &RuntimeKeyspaces<'_, Host>,
    ) -> [Option<Vec<u8>>; KEYSPACES] {
        [
            rk.eth_accounts().get(&PROBE),
            rk.tez_accounts().get(&PROBE),
            rk.evm_world_state().get(&PROBE),
            rk.tez_world_state().get(&PROBE),
            rk.common_world_state().get(&PROBE),
        ]
        .map(|value| value.map(|value| value.to_vec()))
    }

    fn all(value: &[u8]) -> [Option<Vec<u8>>; KEYSPACES] {
        [(); KEYSPACES].map(|()| Some(value.to_vec()))
    }

    #[test]
    fn start_safe_copies_every_keyspace_under_tmp() {
        let mut host = seeded_host();
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            let mut copy = rk.start_safe().unwrap();
            assert_eq!(names(&copy), TMP_NAMES);
            assert_eq!(get_probes(&copy), all(b"before"));
            set_probes(&mut copy, b"after");
            let inner = copy.start_safe().unwrap();
            assert_eq!(names(&inner), TMP_TMP_NAMES);
            assert_eq!(get_probes(&inner), all(b"after"));
        }
        // Dropped unclosed: the writes stay in the copy.
        assert_eq!(probes_in(&mut host, LIVE_NAMES), all(b"before"));
        assert_eq!(probes_in(&mut host, TMP_NAMES), all(b"after"));
        assert_eq!(probes_in(&mut host, TMP_TMP_NAMES), all(b"after"));
    }

    #[test]
    fn promote_from_moves_the_writes_to_the_parent() {
        let mut host = seeded_host();
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            let mut copy = rk.start_safe().unwrap();
            set_probes(&mut copy, b"after");
            let keyspaces = copy.into_keyspaces().unwrap();
            rk.promote_from(keyspaces).unwrap();
            assert_eq!(get_probes(&rk), all(b"after"));
        }
        assert_eq!(probes_in(&mut host, LIVE_NAMES), all(b"after"));
        assert_eq!(probes_in(&mut host, TMP_NAMES), NONE);
        assert_eq!(host.store_has(&TMP_PATH).unwrap(), None);
    }

    #[test]
    fn revert_safe_leaves_the_parent_untouched() {
        let mut host = seeded_host();
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            let mut copy = rk.start_safe().unwrap();
            set_probes(&mut copy, b"after");
            copy.revert_safe().unwrap();
            assert_eq!(get_probes(&rk), all(b"before"));
        }
        assert_eq!(probes_in(&mut host, LIVE_NAMES), all(b"before"));
        assert_eq!(probes_in(&mut host, TMP_NAMES), NONE);
        assert_eq!(host.store_has(&TMP_PATH).unwrap(), None);
    }

    #[test]
    fn revert_safe_refuses_a_handle_that_is_not_a_copy() {
        let mut host = seeded_host();
        let rk = RuntimeKeyspaces::init(&mut host).unwrap();
        assert_eq!(rk.revert_safe(), Err(SafeCopyError::NotACopy));
        assert_eq!(probes_in(&mut host, LIVE_NAMES), all(b"before"));
    }

    #[test]
    fn a_reverted_inner_copy_leaves_the_outer_writes() {
        let mut host = seeded_host();
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            let mut outer = rk.start_safe().unwrap();
            set_probes(&mut outer, b"outer");
            let mut inner = outer.start_safe().unwrap();
            assert_eq!(get_probes(&inner), all(b"outer"));
            set_probes(&mut inner, b"inner");
            inner.revert_safe().unwrap();
            assert_eq!(get_probes(&outer), all(b"outer"));
            let keyspaces = outer.into_keyspaces().unwrap();
            rk.promote_from(keyspaces).unwrap();
        }
        assert_eq!(probes_in(&mut host, LIVE_NAMES), all(b"outer"));
        assert_eq!(probes_in(&mut host, TMP_TMP_NAMES), NONE);
        assert_eq!(host.store_has(&TMP_PATH).unwrap(), None);
    }

    #[test]
    fn a_promoted_inner_copy_reaches_live_only_with_the_outer_one() {
        let mut host = seeded_host();
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            let mut outer = rk.start_safe().unwrap();
            let mut inner = outer.start_safe().unwrap();
            set_probes(&mut inner, b"after");
            let keyspaces = inner.into_keyspaces().unwrap();
            outer.promote_from(keyspaces).unwrap();
            assert_eq!(names(&outer), TMP_NAMES);
            assert_eq!(get_probes(&outer), all(b"after"));
        }
        // The outer copy, dropped unclosed, holds the writes; live does not.
        assert_eq!(probes_in(&mut host, LIVE_NAMES), all(b"before"));
        assert_eq!(probes_in(&mut host, TMP_TMP_NAMES), NONE);
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            let outer = rk.resume_safe().unwrap();
            let keyspaces = outer.into_keyspaces().unwrap();
            rk.promote_from(keyspaces).unwrap();
        }
        assert_eq!(probes_in(&mut host, LIVE_NAMES), all(b"after"));
        assert_eq!(host.store_has(&TMP_PATH).unwrap(), None);
    }

    #[test]
    fn the_keyspaces_of_a_grandchild_promote_into_the_root() {
        let mut host = seeded_host();
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            let mut outer = rk.start_safe().unwrap();
            set_probes(&mut outer, b"outer");
            let mut inner = outer.start_safe().unwrap();
            set_probes(&mut inner, b"inner");
            let keyspaces = inner.into_keyspaces().unwrap();
            drop(outer);
            rk.promote_from(keyspaces).unwrap();
            assert_eq!(get_probes(&rk), all(b"inner"));
        }
        assert_eq!(probes_in(&mut host, LIVE_NAMES), all(b"inner"));
        assert_eq!(probes_in(&mut host, TMP_TMP_NAMES), NONE);
        assert_eq!(host.store_has(&TMP_PATH).unwrap(), None);
    }

    #[test]
    fn resume_safe_fails_without_a_copy() {
        let mut host = seeded_host();
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        assert_eq!(rk.resume_safe().err(), Some(SafeCopyError::NoCopy));

        let mut copy = rk.start_safe().unwrap();
        set_probes(&mut copy, b"after");
        let keyspaces = copy.into_keyspaces().unwrap();
        rk.promote_from(keyspaces).unwrap();
        assert_eq!(rk.resume_safe().err(), Some(SafeCopyError::NoCopy));

        rk.start_safe().unwrap().revert_safe().unwrap();
        assert_eq!(rk.resume_safe().err(), Some(SafeCopyError::NoCopy));
        assert_eq!(get_probes(&rk), all(b"after"));
    }

    #[test]
    fn resume_safe_reopens_the_copy_of_a_dropped_handle() {
        let mut host = seeded_host();
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            let mut copy = rk.start_safe().unwrap();
            set_probes(&mut copy, b"after");
        }
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        assert_eq!(get_probes(&rk), all(b"before"));
        let copy = rk.resume_safe().unwrap();
        assert_eq!(names(&copy), TMP_NAMES);
        assert_eq!(get_probes(&copy), all(b"after"));
        let keyspaces = copy.into_keyspaces().unwrap();
        rk.promote_from(keyspaces).unwrap();
        assert_eq!(get_probes(&rk), all(b"after"));
        assert_eq!(rk.host().store_has(&TMP_PATH).unwrap(), None);
    }

    /// A raw path outside the keyspaces.
    const RAW: RefPath = RefPath::assert_from(b"/raw");

    #[test]
    fn start_safe_deletes_what_a_dropped_copy_left_and_resume_safe_keeps_it() {
        let tmp_raw = RefPath::assert_from(b"/tmp/raw");
        let mut host = seeded_host();
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            let mut copy = rk.start_safe().unwrap();
            copy.host_mut().store_write_all(&RAW, b"left").unwrap();
            set_probes(&mut copy, b"left");
        }
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            let copy = rk.resume_safe().unwrap();
            assert_eq!(copy.host().store_read_all(&RAW).unwrap(), b"left");
            assert_eq!(get_probes(&copy), all(b"left"));
        }
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        let copy = rk.start_safe().unwrap();
        assert_eq!(copy.host().host.store_has(&tmp_raw).unwrap(), None);
        assert_eq!(get_probes(&copy), all(b"before"));
    }

    #[test]
    fn start_safe_failing_partway_writes_nothing() {
        let leftover = RefPath::assert_from(b"/tmp/raw");
        let mut host = seeded_host();
        host.store_write_all(&leftover, b"left").unwrap();
        // Held, so loading the copy of `/tez/world_state` fails.
        let held = host
            .load_or_create(Name::from_static("/tmp/tez/world_state"))
            .unwrap();
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            assert_eq!(
                rk.start_safe().err(),
                Some(SafeCopyError::Loader(KeySpaceLoaderError::AlreadyLoaded))
            );
            assert_eq!(rk.host().store_read_all(&leftover).unwrap(), b"left");
        }
        assert_eq!(held.get(&PROBE), None);
        drop(held);
        assert_eq!(probes_in(&mut host, TMP_NAMES), NONE);
    }

    /// The raw accesses of a copy go under its prefix, and are dropped when it
    /// closes: only its keyspaces are promoted.
    #[test]
    fn raw_accesses_follow_the_copy_and_are_not_promoted() {
        let tmp_raw = RefPath::assert_from(b"/tmp/raw");
        let tmp_tmp_raw = RefPath::assert_from(b"/tmp/tmp/raw");
        let mut host = seeded_host();
        host.store_write_all(&RAW, b"live").unwrap();
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            let mut outer = rk.start_safe().unwrap();
            // Only the keyspaces are copied.
            assert_eq!(outer.host().store_has(&RAW).unwrap(), None);
            outer.host_mut().store_write_all(&RAW, b"outer").unwrap();
            set_probes(&mut outer, b"outer");
            assert_eq!(
                outer.host().host.store_read_all(&tmp_raw).unwrap(),
                b"outer"
            );
            assert_eq!(outer.host().host.store_read_all(&RAW).unwrap(), b"live");
            let mut inner = outer.start_safe().unwrap();
            assert_eq!(inner.host().store_has(&RAW).unwrap(), None);
            inner.host_mut().store_write_all(&RAW, b"inner").unwrap();
            assert_eq!(
                inner.host().host.store_read_all(&tmp_tmp_raw).unwrap(),
                b"inner"
            );
            inner.revert_safe().unwrap();
            assert_eq!(outer.host().store_read_all(&RAW).unwrap(), b"outer");
            let keyspaces = outer.into_keyspaces().unwrap();
            rk.promote_from(keyspaces).unwrap();
            assert_eq!(get_probes(&rk), all(b"outer"));
        }
        assert_eq!(host.store_read_all(&RAW).unwrap(), b"live");
        assert_eq!(host.store_has(&TMP_PATH).unwrap(), None);
    }

    #[test]
    fn revert_safe_deletes_the_raw_writes_outside_the_keyspaces() {
        let mut host = seeded_host();
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        let mut copy = rk.start_safe().unwrap();
        copy.host_mut().store_write_all(&RAW, b"inside").unwrap();
        copy.revert_safe().unwrap();
        assert_eq!(rk.host().store_has(&RAW).unwrap(), None);
        assert_eq!(rk.host().store_has(&TMP_PATH).unwrap(), None);
    }

    #[test]
    fn a_savepoint_of_the_parent_is_usable_again_after_promote() {
        let mut host = seeded_host();
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        rk.michelson_savepoint().unwrap();
        rk.tez_accounts_mut().set(&PROBE, b"outer").unwrap();
        let mut copy = rk.start_safe().unwrap();
        assert_eq!(copy.michelson_snapshot().len(), 0);
        assert_eq!(copy.michelson_rollback(), Err(SnapshotError::NoSavepoint));
        assert_eq!(
            copy.michelson_release_to(1),
            Err(SnapshotError::ReleaseAboveHeight { height: 1, len: 0 })
        );
        copy.tez_accounts_mut().set(&PROBE, b"inner").unwrap();
        let keyspaces = copy.into_keyspaces().unwrap();
        rk.promote_from(keyspaces).unwrap();

        assert_eq!(rk.michelson_snapshot().len(), 1);
        rk.michelson_rollback().unwrap();
        assert_eq!(
            rk.tez_accounts().get(&PROBE).as_deref(),
            Some(&b"before"[..])
        );
    }

    #[test]
    fn the_savepoints_of_a_copy_are_named_after_it() {
        let backup = RefPath::assert_from(b"/__savepoint/0/tmp/tez/tez_accounts/probe");
        let mut host = seeded_host();
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        let mut copy = rk.start_safe().unwrap();
        copy.michelson_savepoint().unwrap();
        assert_eq!(copy.host().host.store_read_all(&backup).unwrap(), b"before");
        copy.tez_accounts_mut().set(&PROBE, b"after").unwrap();
        copy.michelson_release_to(0).unwrap();
        let keyspaces = copy.into_keyspaces().unwrap();
        rk.promote_from(keyspaces).unwrap();
        assert_eq!(rk.host().store_has(&backup).unwrap(), None);
        assert_eq!(
            rk.tez_accounts().get(&PROBE).as_deref(),
            Some(&b"after"[..])
        );
    }

    #[test]
    fn closing_a_copy_with_a_savepoint_open_fails() {
        let mut host = seeded_host();
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        let mut copy = rk.start_safe().unwrap();
        copy.michelson_savepoint().unwrap();
        assert_eq!(
            copy.into_keyspaces().err(),
            Some(SafeCopyError::SavepointsOpen(1))
        );
        let mut copy = rk.resume_safe().unwrap();
        copy.michelson_savepoint().unwrap();
        assert_eq!(copy.revert_safe(), Err(SafeCopyError::SavepointsOpen(1)));
    }

    fn map(id: i64) -> BigMapKeyspaceId {
        BigMapKeyspaceId(id)
    }

    /// The value at the probe of big map `id`, on `loader`, under `prefix`.
    fn map_probe_in(
        loader: &mut impl KeySpaceLoader,
        prefix: &str,
        id: i64,
    ) -> Option<Vec<u8>> {
        let name = Name::try_from(format!("{prefix}/tez/big_maps/{id}")).unwrap();
        loader.load_or_create(name).unwrap().get(&PROBE)
    }

    /// A host whose big map 0 holds `before` at the probe.
    fn host_with_map() -> MockKernelHost {
        let mut host = seeded_host();
        RuntimeKeyspaces::init(&mut host)
            .unwrap()
            .big_map_mut(&map(0))
            .unwrap()
            .set(&PROBE, b"before")
            .unwrap();
        host
    }

    #[test]
    fn big_map_ids_display_in_decimal() {
        assert_eq!(map(42).to_string(), "42");
        assert_eq!(map(-3).to_string(), "-3");
        assert_eq!(map(i64::MIN).to_string(), "-9223372036854775808");
    }

    #[test]
    fn a_big_map_is_loaded_on_first_access_only() {
        let mut host = host_with_map();
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            assert_eq!(
                rk.big_map(&map(0)).unwrap().name().to_string(),
                "/tez/big_maps/0"
            );
            assert_eq!(
                rk.big_map(&map(0)).unwrap().get(&PROBE).as_deref(),
                Some(&b"before"[..])
            );
            // Loaded once, then held.
            rk.big_map_mut(&map(0))
                .unwrap()
                .set(&PROBE, b"after")
                .unwrap();
            assert_eq!(
                rk.big_map(&map(0)).unwrap().get(&PROBE).as_deref(),
                Some(&b"after"[..])
            );
            // A map never accessed is not loaded: it can still be loaded elsewhere.
            assert!(rk
                .host_mut()
                .host
                .load_or_create(Name::from_static("/tez/big_maps/1"))
                .is_ok());
        }
        assert_eq!(map_probe_in(&mut host, "", 0), Some(b"after".to_vec()));
    }

    #[test]
    fn a_copy_fills_a_big_map_from_its_parent_and_promotes_it() {
        let mut host = host_with_map();
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            let mut copy = rk.start_safe().unwrap();
            assert_eq!(
                copy.big_map(&map(0)).unwrap().name().to_string(),
                "/tmp/tez/big_maps/0"
            );
            assert_eq!(
                copy.big_map(&map(0)).unwrap().get(&PROBE).as_deref(),
                Some(&b"before"[..])
            );
            copy.big_map_mut(&map(0))
                .unwrap()
                .set(&PROBE, b"after")
                .unwrap();
            let keyspaces = copy.into_keyspaces().unwrap();
            assert_eq!(
                rk.big_map(&map(0)).unwrap().get(&PROBE).as_deref(),
                Some(&b"before"[..])
            );
            rk.promote_from(keyspaces).unwrap();
            assert_eq!(
                rk.big_map(&map(0)).unwrap().get(&PROBE).as_deref(),
                Some(&b"after"[..])
            );
        }
        assert_eq!(map_probe_in(&mut host, "", 0), Some(b"after".to_vec()));
        assert_eq!(map_probe_in(&mut host, "/tmp", 0), None);
        assert_eq!(host.store_has(&TMP_PATH).unwrap(), None);
    }

    #[test]
    fn revert_safe_clears_the_big_maps_of_the_copy() {
        let mut host = host_with_map();
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            let mut copy = rk.start_safe().unwrap();
            copy.big_map_mut(&map(0))
                .unwrap()
                .set(&PROBE, b"after")
                .unwrap();
            copy.big_map_mut(&map(1))
                .unwrap()
                .set(&PROBE, b"new")
                .unwrap();
            copy.revert_safe().unwrap();
            assert_eq!(
                rk.big_map(&map(0)).unwrap().get(&PROBE).as_deref(),
                Some(&b"before"[..])
            );
            assert_eq!(rk.big_map(&map(1)).unwrap().get(&PROBE), None);
        }
        assert_eq!(map_probe_in(&mut host, "/tmp", 0), None);
        assert_eq!(map_probe_in(&mut host, "/tmp", 1), None);
        assert_eq!(host.store_has(&TMP_PATH).unwrap(), None);
    }

    #[test]
    fn a_big_map_cleared_in_a_copy_is_cleared_by_promote() {
        let mut host = host_with_map();
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            let mut copy = rk.start_safe().unwrap();
            copy.big_map_mut(&map(0)).unwrap().clear();
            let keyspaces = copy.into_keyspaces().unwrap();
            rk.promote_from(keyspaces).unwrap();
        }
        assert_eq!(map_probe_in(&mut host, "", 0), None);
        assert_eq!(
            host.store_has(&RefPath::assert_from(b"/tez/big_maps/0"))
                .unwrap(),
            None
        );
    }

    #[test]
    fn an_inner_copy_fills_a_big_map_through_the_chain_of_copies() {
        let mut host = host_with_map();
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            let mut outer = rk.start_safe().unwrap();
            let mut inner = outer.start_safe().unwrap();
            // Neither `rk` nor `outer` loaded map 0: both load it for `inner`.
            assert_eq!(
                inner.big_map(&map(0)).unwrap().get(&PROBE).as_deref(),
                Some(&b"before"[..])
            );
            inner
                .big_map_mut(&map(0))
                .unwrap()
                .set(&PROBE, b"inner")
                .unwrap();
            let keyspaces = inner.into_keyspaces().unwrap();
            assert_eq!(
                outer.big_map(&map(0)).unwrap().get(&PROBE).as_deref(),
                Some(&b"before"[..])
            );
            outer.promote_from(keyspaces).unwrap();
            assert_eq!(
                outer.big_map(&map(0)).unwrap().get(&PROBE).as_deref(),
                Some(&b"inner"[..])
            );
            // Map 1 was never written.
            assert_eq!(outer.big_map(&map(1)).unwrap().get(&PROBE), None);
            let keyspaces = outer.into_keyspaces().unwrap();
            assert_eq!(
                rk.big_map(&map(0)).unwrap().get(&PROBE).as_deref(),
                Some(&b"before"[..])
            );
            rk.promote_from(keyspaces).unwrap();
        }
        assert_eq!(map_probe_in(&mut host, "", 0), Some(b"inner".to_vec()));
        assert_eq!(host.store_has(&TMP_PATH).unwrap(), None);
    }

    #[test]
    fn an_inner_copy_sees_the_writes_of_the_outer_one() {
        let mut host = host_with_map();
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        let mut outer = rk.start_safe().unwrap();
        outer
            .big_map_mut(&map(0))
            .unwrap()
            .set(&PROBE, b"outer")
            .unwrap();
        let mut inner = outer.start_safe().unwrap();
        assert_eq!(
            inner.big_map(&map(0)).unwrap().get(&PROBE).as_deref(),
            Some(&b"outer"[..])
        );
        inner.revert_safe().unwrap();
        assert_eq!(
            outer.big_map(&map(0)).unwrap().get(&PROBE).as_deref(),
            Some(&b"outer"[..])
        );
    }

    #[test]
    fn big_map_copy_overwrites_the_target_with_the_source() {
        let mut host = host_with_map();
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            rk.big_map_mut(&map(1))
                .unwrap()
                .set(&PROBE, b"stale")
                .unwrap();
            let other = Key::from_static(b"/other");
            rk.big_map_mut(&map(1))
                .unwrap()
                .set(&other, b"stale")
                .unwrap();
            let mut copy = rk.start_safe().unwrap();
            copy.big_map_copy(&map(0), &map(1)).unwrap();
            assert_eq!(
                copy.big_map(&map(1)).unwrap().get(&PROBE).as_deref(),
                Some(&b"before"[..])
            );
            assert_eq!(copy.big_map(&map(1)).unwrap().get(&other), None);
            // A map copied onto itself is left as is.
            copy.big_map_copy(&map(0), &map(0)).unwrap();
            assert_eq!(
                copy.big_map(&map(0)).unwrap().get(&PROBE).as_deref(),
                Some(&b"before"[..])
            );
            let keyspaces = copy.into_keyspaces().unwrap();
            rk.promote_from(keyspaces).unwrap();
        }
        assert_eq!(map_probe_in(&mut host, "", 1), Some(b"before".to_vec()));
        assert_eq!(map_probe_in(&mut host, "", 0), Some(b"before".to_vec()));
    }

    #[test]
    fn big_map_copy_failing_writes_nothing() {
        let mut host = host_with_map();
        let held = host
            .load_or_create(Name::from_static("/tez/big_maps/0"))
            .unwrap();
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            rk.big_map_mut(&map(1))
                .unwrap()
                .set(&PROBE, b"kept")
                .unwrap();
            assert_eq!(
                rk.big_map_copy(&map(0), &map(1)),
                Err(BigMapError::Loader(KeySpaceLoaderError::AlreadyLoaded))
            );
            assert_eq!(
                rk.big_map(&map(1)).unwrap().get(&PROBE).as_deref(),
                Some(&b"kept"[..])
            );
        }
        drop(held);
        assert_eq!(map_probe_in(&mut host, "", 1), Some(b"kept".to_vec()));
    }

    #[test]
    fn promote_from_failing_to_load_a_big_map_moves_nothing() {
        let mut host = host_with_map();
        let held = host
            .load_or_create(Name::from_static("/tez/big_maps/1"))
            .unwrap();
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            let mut copy = rk.start_safe().unwrap();
            set_probes(&mut copy, b"after");
            copy.big_map_mut(&map(0))
                .unwrap()
                .set(&PROBE, b"after")
                .unwrap();
            // Filled from storage by `rk`, so it is loaded under its own name.
            let id = map(1);
            copy.big_maps
                .get_or_load(copy.host.host, &id, Fill::AsStored)
                .unwrap();
            let keyspaces = copy.into_keyspaces().unwrap();
            assert_eq!(
                rk.promote_from(keyspaces),
                Err(SafeCopyError::Loader(KeySpaceLoaderError::AlreadyLoaded))
            );
            assert_eq!(get_probes(&rk), all(b"before"));
            assert_eq!(
                rk.big_map(&map(0)).unwrap().get(&PROBE).as_deref(),
                Some(&b"before"[..])
            );
        }
        drop(held);
    }

    /// The record of the big maps loaded of `rk`, as stored.
    fn record_of<Host: KeySpaceLoader>(
        rk: &RuntimeKeyspaces<'_, Host>,
    ) -> Option<Vec<u8>> {
        rk.tez_world_state().get(&LOADED_BIG_MAPS)
    }

    /// The record of the big maps loaded that holds `ids`, in order.
    fn record(ids: &[i64]) -> Vec<u8> {
        ids.iter().flat_map(|id| id.to_be_bytes()).collect()
    }

    #[test]
    fn a_copy_records_each_big_map_it_accesses_once() {
        let mut host = host_with_map();
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        rk.big_map(&map(0)).unwrap();
        // A handle with no prefix records nothing.
        assert_eq!(record_of(&rk), None);
        let mut copy = rk.start_safe().unwrap();
        copy.big_map(&map(0)).unwrap();
        copy.big_map_mut(&map(-1)).unwrap();
        copy.big_map_mut(&map(0)).unwrap();
        assert_eq!(record_of(&copy), Some(record(&[0, -1])));
    }

    #[test]
    fn resume_safe_reloads_the_big_maps_the_copy_recorded() {
        let mut host = host_with_map();
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            let mut copy = rk.start_safe().unwrap();
            copy.big_map_mut(&map(0))
                .unwrap()
                .set(&PROBE, b"after")
                .unwrap();
        }
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        let copy = rk.resume_safe().unwrap();
        // Reloaded as stored under the prefix, not filled from `rk` again.
        assert_eq!(
            copy.big_maps.loaded[&map(0)]
                .keyspace
                .get(&PROBE)
                .as_deref(),
            Some(&b"after"[..])
        );
        let keyspaces = copy.into_keyspaces().unwrap();
        rk.promote_from(keyspaces).unwrap();
        assert_eq!(
            rk.big_map(&map(0)).unwrap().get(&PROBE).as_deref(),
            Some(&b"after"[..])
        );
        // The record does not reach a handle with no prefix.
        assert_eq!(record_of(&rk), None);
        assert_eq!(rk.host().store_has(&TMP_PATH).unwrap(), None);
    }

    #[test]
    fn revert_safe_clears_the_big_maps_of_a_resumed_copy() {
        let mut host = host_with_map();
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            let mut copy = rk.start_safe().unwrap();
            copy.big_map_mut(&map(0))
                .unwrap()
                .set(&PROBE, b"after")
                .unwrap();
        }
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        rk.resume_safe().unwrap().revert_safe().unwrap();
        assert_eq!(
            rk.big_map(&map(0)).unwrap().get(&PROBE).as_deref(),
            Some(&b"before"[..])
        );
        assert_eq!(rk.host().store_has(&TMP_PATH).unwrap(), None);
    }

    #[test]
    fn a_promoted_inner_copy_records_its_big_maps_in_the_outer_one() {
        let mut host = host_with_map();
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            let mut outer = rk.start_safe().unwrap();
            // `outer` loads map 0 to fill `inner`: that alone records nothing.
            let mut inner = outer.start_safe().unwrap();
            inner.big_map(&map(0)).unwrap();
            inner.revert_safe().unwrap();
            assert_eq!(record_of(&outer), None);

            let mut inner = outer.start_safe().unwrap();
            inner
                .big_map_mut(&map(0))
                .unwrap()
                .set(&PROBE, b"inner")
                .unwrap();
            let keyspaces = inner.into_keyspaces().unwrap();
            outer.promote_from(keyspaces).unwrap();
            assert_eq!(record_of(&outer), Some(record(&[0])));
        }
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        let keyspaces = rk.resume_safe().unwrap().into_keyspaces().unwrap();
        rk.promote_from(keyspaces).unwrap();
        assert_eq!(
            rk.big_map(&map(0)).unwrap().get(&PROBE).as_deref(),
            Some(&b"inner"[..])
        );
    }

    #[test]
    fn an_inner_copy_inherits_the_record_of_the_outer_one() {
        let mut host = host_with_map();
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        // A record left on a handle with no prefix is not inherited.
        rk.tez_world_state_mut()
            .set(&LOADED_BIG_MAPS, record(&[7]))
            .unwrap();
        let mut outer = rk.start_safe().unwrap();
        assert_eq!(record_of(&outer), None);
        outer.big_map(&map(0)).unwrap();
        let mut inner = outer.start_safe().unwrap();
        assert_eq!(record_of(&inner), Some(record(&[0])));
        inner.big_map(&map(1)).unwrap();
        assert_eq!(record_of(&inner), Some(record(&[0, 1])));
    }

    #[test]
    fn big_map_copy_records_the_target_it_fills() {
        let mut host = host_with_map();
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            let mut copy = rk.start_safe().unwrap();
            copy.big_map_copy(&map(0), &map(1)).unwrap();
            assert_eq!(record_of(&copy), Some(record(&[0, 1])));
        }
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        let keyspaces = rk.resume_safe().unwrap().into_keyspaces().unwrap();
        rk.promote_from(keyspaces).unwrap();
        assert_eq!(
            rk.big_map(&map(1)).unwrap().get(&PROBE).as_deref(),
            Some(&b"before"[..])
        );
    }

    #[test]
    fn big_map_copy_failing_in_a_copy_leaves_the_target_unloaded() {
        let mut host = host_with_map();
        RuntimeKeyspaces::init(&mut host)
            .unwrap()
            .big_map_mut(&map(1))
            .unwrap()
            .set(&PROBE, b"one")
            .unwrap();
        let held = host
            .load_or_create(Name::from_static("/tmp/tez/big_maps/0"))
            .unwrap();
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            let mut copy = rk.start_safe().unwrap();
            assert_eq!(
                copy.big_map_copy(&map(0), &map(1)),
                Err(BigMapError::Loader(KeySpaceLoaderError::AlreadyLoaded))
            );
            assert_eq!(record_of(&copy), None);
            // Not loaded unfilled: the next access fills it.
            assert_eq!(
                copy.big_map(&map(1)).unwrap().get(&PROBE).as_deref(),
                Some(&b"one"[..])
            );
        }
        drop(held);
    }

    #[test]
    fn resume_safe_fails_on_a_malformed_record() {
        let mut host = host_with_map();
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            let mut copy = rk.start_safe().unwrap();
            // An entry cut short.
            copy.tez_world_state_mut()
                .set(&LOADED_BIG_MAPS, [0; RECORD_ENTRY_SIZE - 1])
                .unwrap();
        }
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        assert_eq!(
            rk.resume_safe().err(),
            Some(SafeCopyError::BigMap(BigMapError::MalformedRecord))
        );
    }

    #[test]
    fn big_maps_over_safe_storage_are_under_its_mirror() {
        let mut host = host_with_map();
        let mut safe =
            SafeStorage::new(&mut host, vec![OwnedPath::from(BIG_MAPS_ROOT_PATH)]);
        safe.start().unwrap();
        {
            let mut rk = RuntimeKeyspaces::init(&mut safe).unwrap();
            let mut copy = rk.start_safe().unwrap();
            assert_eq!(
                copy.big_map(&map(0)).unwrap().name().to_string(),
                "/tmp/tmp/tez/big_maps/0"
            );
            copy.big_map_mut(&map(0))
                .unwrap()
                .set(&PROBE, b"after")
                .unwrap();
            let keyspaces = copy.into_keyspaces().unwrap();
            rk.promote_from(keyspaces).unwrap();
            assert_eq!(
                rk.big_map(&map(0)).unwrap().name().to_string(),
                "/tmp/tez/big_maps/0"
            );
        }
        assert_eq!(
            map_probe_in(safe.host_mut(), "", 0),
            Some(b"before".to_vec())
        );
        safe.promote().unwrap();
        assert_eq!(map_probe_in(&mut host, "", 0), Some(b"after".to_vec()));
    }

    fn map_probe<Host: KeySpaceLoader>(
        rk: &mut RuntimeKeyspaces<'_, Host>,
        id: i64,
    ) -> Option<Vec<u8>> {
        rk.big_map(&map(id)).unwrap().get(&PROBE)
    }

    fn set_map_probe<Host: KeySpaceLoader>(
        rk: &mut RuntimeKeyspaces<'_, Host>,
        id: i64,
        value: &[u8],
    ) {
        rk.big_map_mut(&map(id))
            .unwrap()
            .set(&PROBE, value)
            .unwrap();
    }

    #[test]
    fn a_big_map_loaded_before_a_savepoint_is_rolled_back_with_it() {
        let mut host = host_with_map();
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        assert_eq!(map_probe(&mut rk, 0), Some(b"before".to_vec()));
        rk.michelson_savepoint().unwrap();
        set_map_probe(&mut rk, 0, b"after");
        rk.michelson_restore_top().unwrap();
        assert_eq!(map_probe(&mut rk, 0), Some(b"before".to_vec()));
        set_map_probe(&mut rk, 0, b"after");
        rk.michelson_rollback().unwrap();
        assert_eq!(map_probe(&mut rk, 0), Some(b"before".to_vec()));
        assert_eq!(rk.michelson_snapshot().len(), 0);
    }

    #[test]
    fn a_big_map_loaded_under_savepoints_takes_one_backup_for_all() {
        let backup_0 = RefPath::assert_from(b"/__savepoint/0/tez/big_maps/0/probe");
        let backup_1 = RefPath::assert_from(b"/__savepoint/1/tez/big_maps/0/probe");
        let mut host = host_with_map();
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        rk.michelson_savepoint().unwrap();
        rk.michelson_savepoint().unwrap();
        set_map_probe(&mut rk, 0, b"two");
        assert_eq!(rk.host().store_read_all(&backup_0).unwrap(), b"before");
        assert_eq!(rk.host().store_has(&backup_1).unwrap(), None);
        // The backup stands for both savepoints: it is kept for the first.
        rk.michelson_rollback().unwrap();
        assert_eq!(map_probe(&mut rk, 0), Some(b"before".to_vec()));
        assert_eq!(rk.host().store_read_all(&backup_0).unwrap(), b"before");
        set_map_probe(&mut rk, 0, b"one");
        rk.michelson_rollback().unwrap();
        assert_eq!(map_probe(&mut rk, 0), Some(b"before".to_vec()));
        assert_eq!(rk.host().store_has(&backup_0).unwrap(), None);
    }

    #[test]
    fn a_savepoint_after_the_load_backs_the_big_map_up_on_its_own() {
        let mut host = host_with_map();
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        rk.michelson_savepoint().unwrap();
        rk.michelson_savepoint().unwrap();
        set_map_probe(&mut rk, 0, b"two");
        rk.michelson_savepoint().unwrap();
        set_map_probe(&mut rk, 0, b"three");
        rk.michelson_rollback().unwrap();
        assert_eq!(map_probe(&mut rk, 0), Some(b"two".to_vec()));
        // Releasing down to the first savepoint keeps the backup standing
        // for it.
        rk.michelson_release_to(1).unwrap();
        rk.michelson_rollback().unwrap();
        assert_eq!(map_probe(&mut rk, 0), Some(b"before".to_vec()));
        assert_eq!(rk.michelson_rollback(), Err(SnapshotError::NoSavepoint));
    }

    #[test]
    fn michelson_release_all_drops_the_big_map_backups() {
        let backup = RefPath::assert_from(b"/__savepoint/0/tez/big_maps/0/probe");
        let mut host = host_with_map();
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        rk.michelson_savepoint().unwrap();
        set_map_probe(&mut rk, 0, b"after");
        assert_eq!(rk.host().store_read_all(&backup).unwrap(), b"before");
        rk.michelson_release_all();
        assert_eq!(rk.host().store_has(&backup).unwrap(), None);
        assert_eq!(map_probe(&mut rk, 0), Some(b"after".to_vec()));
        // The stacks start again at index 0.
        rk.michelson_savepoint().unwrap();
        assert_eq!(rk.host().store_read_all(&backup).unwrap(), b"after");
    }

    #[test]
    fn a_failing_savepoint_opens_none_on_the_accounts_or_the_big_maps() {
        let accounts_backup =
            RefPath::assert_from(b"/__savepoint/0/tez/tez_accounts/probe");
        let mut host = host_with_map();
        let held = host
            .load_or_create(Name::from_static("/__savepoint/0/tez/big_maps/1"))
            .unwrap();
        {
            let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
            set_map_probe(&mut rk, 0, b"zero");
            set_map_probe(&mut rk, 1, b"one");
            assert_eq!(
                rk.michelson_savepoint(),
                Err(SnapshotError::Loader(KeySpaceLoaderError::AlreadyLoaded))
            );
            assert_eq!(rk.michelson_snapshot().len(), 0);
            assert_eq!(rk.host().store_has(&accounts_backup).unwrap(), None);
            assert_eq!(rk.michelson_rollback(), Err(SnapshotError::NoSavepoint));
            assert_eq!(map_probe(&mut rk, 0), Some(b"zero".to_vec()));
        }
        drop(held);
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        rk.michelson_savepoint().unwrap();
        set_map_probe(&mut rk, 1, b"after");
        rk.michelson_rollback().unwrap();
        assert_eq!(map_probe(&mut rk, 1), Some(b"one".to_vec()));
    }

    #[test]
    fn a_big_map_promoted_under_a_savepoint_rolls_back_to_the_parent_one() {
        let mut host = host_with_map();
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        set_map_probe(&mut rk, 2, b"old");
        let mut outer = rk.start_safe().unwrap();
        outer.michelson_savepoint().unwrap();
        let mut inner = outer.start_safe().unwrap();
        set_map_probe(&mut inner, 0, b"inner");
        set_map_probe(&mut inner, 1, b"new");
        inner.big_map_copy(&map(0), &map(2)).unwrap();
        let keyspaces = inner.into_keyspaces().unwrap();
        // `outer` loads the maps under its savepoint: filled from `rk`, so
        // their backups hold what they held before the promotion.
        outer.promote_from(keyspaces).unwrap();
        assert_eq!(map_probe(&mut outer, 0), Some(b"inner".to_vec()));
        assert_eq!(map_probe(&mut outer, 2), Some(b"inner".to_vec()));
        outer.michelson_rollback().unwrap();
        assert_eq!(map_probe(&mut outer, 0), Some(b"before".to_vec()));
        assert_eq!(map_probe(&mut outer, 1), None);
        assert_eq!(map_probe(&mut outer, 2), Some(b"old".to_vec()));
    }

    #[test]
    fn big_map_copy_under_a_savepoint_is_rolled_back() {
        let mut host = host_with_map();
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        let mut copy = rk.start_safe().unwrap();
        set_map_probe(&mut copy, 0, b"zero");
        copy.michelson_savepoint().unwrap();
        copy.big_map_copy(&map(0), &map(1)).unwrap();
        assert_eq!(map_probe(&mut copy, 1), Some(b"zero".to_vec()));
        copy.michelson_rollback().unwrap();
        assert_eq!(map_probe(&mut copy, 1), None);
        assert_eq!(map_probe(&mut copy, 0), Some(b"zero".to_vec()));
    }

    #[test]
    fn closing_a_copy_with_a_big_map_savepoint_open_fails() {
        let mut host = host_with_map();
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        let mut copy = rk.start_safe().unwrap();
        copy.michelson_savepoint().unwrap();
        set_map_probe(&mut copy, 0, b"after");
        assert_eq!(
            copy.into_keyspaces().err(),
            Some(SafeCopyError::SavepointsOpen(1))
        );
    }

    /// A step of the Michelson journal over a handle, for
    /// [`lazy_big_maps_follow_the_savepoints_as_eager_ones`].
    #[derive(Clone, Copy, Debug)]
    enum Step {
        Savepoint,
        Write,
        CopyOver,
        Rollback,
        RestoreTop,
        ReleaseTop,
        ReleaseToOne,
        ReleaseAll,
    }

    const STEPS: [Step; 8] = [
        Step::Savepoint,
        Step::Write,
        Step::CopyOver,
        Step::Rollback,
        Step::RestoreTop,
        Step::ReleaseTop,
        Step::ReleaseToOne,
        Step::ReleaseAll,
    ];

    /// What each step returned, and what big maps 0 and 1 and the accounts
    /// hold at the probe at the end.
    type StepsRun = (Vec<Result<(), SnapshotError>>, [Option<Vec<u8>>; 3]);

    /// Runs `steps` on big map 0 of `rk`, loaded first if `eager`, and
    /// returns what each step returned and what the maps hold at the end.
    fn run_steps<Host: KeySpaceLoader>(
        rk: &mut RuntimeKeyspaces<'_, Host>,
        steps: &[Step],
        eager: bool,
    ) -> StepsRun {
        if eager {
            rk.big_map(&map(0)).unwrap();
        }
        let results = steps
            .iter()
            .enumerate()
            .map(|(i, step)| match step {
                Step::Savepoint => rk.michelson_savepoint(),
                Step::Write => {
                    let value = format!("v{i}");
                    set_map_probe(rk, 0, value.as_bytes());
                    rk.tez_accounts_mut().set(&PROBE, value).unwrap();
                    Ok(())
                }
                Step::CopyOver => {
                    rk.big_map_copy(&map(1), &map(0)).unwrap();
                    Ok(())
                }
                Step::Rollback => rk.michelson_rollback(),
                Step::RestoreTop => rk.michelson_restore_top(),
                Step::ReleaseTop => {
                    let height = rk.michelson_snapshot().len();
                    rk.michelson_release_to(height.saturating_sub(1))
                }
                Step::ReleaseToOne => rk.michelson_release_to(1),
                Step::ReleaseAll => {
                    rk.michelson_release_all();
                    Ok(())
                }
            })
            .collect();
        let end = [
            map_probe(rk, 0),
            map_probe(rk, 1),
            rk.tez_accounts().get(&PROBE),
        ];
        (results, end)
    }

    /// Every sequence of `len` steps.
    fn sequences(len: usize) -> Vec<Vec<Step>> {
        (0..len).fold(vec![vec![]], |sequences, _| {
            sequences
                .into_iter()
                .flat_map(|sequence| {
                    STEPS.iter().map(move |step| {
                        let mut sequence = sequence.clone();
                        sequence.push(*step);
                        sequence
                    })
                })
                .collect()
        })
    }

    /// A map loaded when the steps first touch it ends as a map loaded before
    /// any of them, on a handle or in a safe copy.
    #[test]
    fn lazy_big_maps_follow_the_savepoints_as_eager_ones() {
        for in_copy in [false, true] {
            for steps in sequences(5) {
                let runs = [false, true].map(|eager| {
                    let mut host = host_with_map();
                    set_map_probe(
                        &mut RuntimeKeyspaces::init(&mut host).unwrap(),
                        1,
                        b"other",
                    );
                    let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
                    if in_copy {
                        let mut copy = rk.start_safe().unwrap();
                        run_steps(&mut copy, &steps, eager)
                    } else {
                        run_steps(&mut rk, &steps, eager)
                    }
                });
                assert_eq!(runs[0], runs[1], "in_copy: {in_copy}, steps: {steps:?}");
            }
        }
    }

    #[test]
    fn a_copy_over_safe_storage_is_under_tmp_tmp() {
        let mut host = seeded_host();
        let mut safe = SafeStorage::new(
            &mut host,
            [
                ETH_ACCOUNTS_ROOT_PATH,
                TEZ_ACCOUNTS_ROOT_PATH,
                EVM_WORLD_STATE_ROOT_PATH,
                TEZ_WORLD_STATE_ROOT_PATH,
                COMMON_WORLD_STATE_ROOT_PATH,
            ]
            .map(OwnedPath::from)
            .to_vec(),
        );
        safe.start().unwrap();
        {
            let mut rk = RuntimeKeyspaces::init(&mut safe).unwrap();
            let mut copy = rk.start_safe().unwrap();
            assert_eq!(names(&copy), TMP_TMP_NAMES);
            set_probes(&mut copy, b"after");
            let keyspaces = copy.into_keyspaces().unwrap();
            rk.promote_from(keyspaces).unwrap();
        }
        assert_eq!(probes_in(&mut safe, LIVE_NAMES), all(b"after"));
        assert_eq!(probes_in(safe.host_mut(), LIVE_NAMES), all(b"before"));
        safe.promote().unwrap();
        assert_eq!(probes_in(&mut host, LIVE_NAMES), all(b"after"));
    }
}
