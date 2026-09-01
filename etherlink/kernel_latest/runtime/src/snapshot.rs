// SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! Revertible transactions over a keyspace, backed by durable storage.
//!
//! A [`SnapshottedKeySpace`] is a durable root under a stack of working copies.
//! [`SafeKeyspace::checkpoint`] pushes a copy filled from the layer below, and
//! reads and writes go to the innermost copy. [`SafeKeyspace::commit_inner`]
//! moves that copy into the layer below; [`SafeKeyspace::revert_inner`] deletes
//! it. The durable root changes only when a commit closes the outermost copy.
//!
//! The stack is in memory and a reboot loses it. The copies are durable and
//! survive, so [`SafeKeyspace::resume`] pushes one back without filling it.
//!
//! Copies are named `/__snapshot/frame/<depth>/<root>`. A copy left behind by
//! an abandoned run needs no cleanup: every block uses the same few depths, and
//! [`SafeKeyspace::checkpoint`] overwrites the copy before anything reads it.

use thiserror::Error;
use trait_set::trait_set;

use tezos_smart_rollup_host::storage::StorageV1;
use tezos_smart_rollup_keyspace::{
    Key, KeySpace, KeySpaceLoader, KeySpaceLoaderError, KeySpaceWriteError, Name,
    NameError,
};

/// Why a frame could not be opened or closed.
#[derive(Debug, PartialEq, Eq, Error)]
pub enum SnapshotError {
    /// A keyspace overlapping the working copy's name is already loaded.
    #[error(transparent)]
    Loader(#[from] KeySpaceLoaderError),
    /// A close with an empty stack.
    #[error("no open frame to close")]
    NoOpenFrame,
    /// A depth past [`FrameNumber::MAX`].
    #[error("too many open frames")]
    TooManyFrames,
    /// The root's name plus a frame prefix exceeds the keyspace name limit.
    #[error(transparent)]
    InvalidName(#[from] NameError),
}

/// Prefix every working copy is named under.
const FRAME_PREFIX: &str = "/__snapshot/frame";

/// The number a frame is named by.
type FrameNumber = u32;

/// Number of hex digits a frame number is written on, so that every frame name
/// of one root has the same length.
const FRAME_NUMBER_HEX_DIGITS: usize = std::mem::size_of::<FrameNumber>() * 2;

/// Returns the number naming the frame at `depth`.
///
/// Errors with [`SnapshotError::TooManyFrames`] when `depth` exceeds
/// [`FrameNumber::MAX`].
fn frame_number(depth: usize) -> Result<FrameNumber, SnapshotError> {
    FrameNumber::try_from(depth).map_err(|_| SnapshotError::TooManyFrames)
}

/// Returns the name of `root`'s working copy at `depth`.
///
/// Errors with [`NameError::NameTooLong`] when the result exceeds the keyspace
/// name limit. The depth is zero-padded to a fixed width, so a root that fits
/// at one depth fits at every depth.
fn frame_name(root: &Name, depth: FrameNumber) -> Result<Name, NameError> {
    Name::try_from(format!(
        "{FRAME_PREFIX}/{depth:0FRAME_NUMBER_HEX_DIGITS$x}{root}"
    ))
}

/// A durable keyspace under a stack of working copies.
///
/// Implements [`KeySpace`] on the innermost copy, or on the durable root when
/// the stack is empty.
pub struct SnapshottedKeySpace<KS> {
    /// The durable keyspace. Written only by a commit that closes the outermost
    /// frame.
    root: KS,
    /// One working copy per open frame, outermost first. `frames[d]` holds the
    /// state depth `d` reads and writes.
    frames: Vec<KS>,
}

impl<KS: KeySpace> SnapshottedKeySpace<KS> {
    /// Takes `root` under transactional control, with an empty stack. Reads and
    /// writes reach `root` directly until a frame opens.
    ///
    /// Errors with [`SnapshotError::InvalidName`] when `root`'s name leaves no
    /// room for its working copy names, so a root that could never be
    /// checkpointed fails here instead of at the first
    /// [`SafeKeyspace::checkpoint`].
    pub fn new(root: KS) -> Result<Self, SnapshotError> {
        // Frame names are all the same length, so depth 0 stands in for all.
        frame_name(root.name(), 0)?;
        Ok(Self {
            root,
            frames: Vec::new(),
        })
    }

    /// Returns the innermost working copy, or the durable root when the stack is
    /// empty.
    fn top(&self) -> &KS {
        self.frames.last().unwrap_or(&self.root)
    }

    /// Returns [`Self::top`] mutably.
    fn top_mut(&mut self) -> &mut KS {
        self.frames.last_mut().unwrap_or(&mut self.root)
    }

    /// Returns the durable root, for tests. They cannot load it themselves,
    /// since the stack holds the only handle on that name.
    #[cfg(test)]
    fn root(&self) -> &KS {
        &self.root
    }

    /// Returns the name of this stack's working copy at `depth`.
    fn frame_name(&self, depth: usize) -> Result<Name, SnapshotError> {
        Ok(frame_name(self.root.name(), frame_number(depth)?)?)
    }

    /// Pushes a working copy for the next depth, filled from the layer below.
    ///
    /// The copy holds the full state, not just the frame's own writes: reads
    /// find keys the frame never wrote, deletes remove them, and a commit is a
    /// single move. The fill also overwrites whatever an earlier run left at
    /// the copy's name.
    fn open_frame(
        &mut self,
        loader: &mut impl KeySpaceLoader<KeySpace = KS>,
    ) -> Result<(), SnapshotError> {
        let mut frame = loader.load_or_create(self.frame_name(self.frames.len())?)?;
        frame.copy_from(self.top());
        self.frames.push(frame);
        Ok(())
    }

    /// Pops the innermost frame, moving its copy into the layer below when
    /// `keep` and deleting it otherwise.
    ///
    /// Errors with [`SnapshotError::NoOpenFrame`] on an empty stack.
    fn close_frame(&mut self, keep: bool) -> Result<(), SnapshotError> {
        let mut frame = self.frames.pop().ok_or(SnapshotError::NoOpenFrame)?;
        if keep {
            // One move, so a commit is never cut half way through.
            self.top_mut().move_from(&mut frame);
        } else {
            frame.clear();
        }
        Ok(())
    }
}

/// A keyspace that opens and closes revertible frames over itself.
///
/// Implemented by [`SnapshottedKeySpace`] and by mutable borrows of one.
pub trait SafeKeyspace: KeySpace {
    /// The type the working copies are loaded as.
    type Live: KeySpace;

    /// Opens a frame. Writes from here on land on a copy the layer below does
    /// not see until a commit.
    ///
    /// Errors with [`SnapshotError::TooManyFrames`] past the deepest nameable
    /// frame, and [`SnapshotError::Loader`] when the copy's name is already
    /// loaded.
    fn checkpoint(
        &mut self,
        loader: &mut impl KeySpaceLoader<KeySpace = Self::Live>,
    ) -> Result<(), SnapshotError>;

    /// Reopens the frame a previous run left at the next depth, taking its
    /// working copy as it stands.
    ///
    /// Nothing checks that the copy exists: resuming a frame no run left open
    /// pushes an empty copy, and committing that copy erases the layer below.
    /// Only call this when a block in progress in storage proves the frame
    /// exists.
    ///
    /// Same errors as [`Self::checkpoint`].
    fn resume(
        &mut self,
        loader: &mut impl KeySpaceLoader<KeySpace = Self::Live>,
    ) -> Result<(), SnapshotError>;

    /// Returns the number of open frames.
    fn depth(&self) -> usize;

    /// Moves the innermost frame's copy into the layer below, and pops it.
    ///
    /// Errors with [`SnapshotError::NoOpenFrame`] on an empty stack.
    fn commit_inner(&mut self) -> Result<(), SnapshotError>;

    /// Deletes the innermost frame's copy, and pops it.
    ///
    /// Errors with [`SnapshotError::NoOpenFrame`] on an empty stack.
    fn revert_inner(&mut self) -> Result<(), SnapshotError>;
}

trait_set! {
    /// A host that reaches durable storage and loads the keyspaces a
    /// [`SafeKeyspace`] transaction runs over.
    ///
    /// Blanket-implemented for every host meeting both bounds.
    pub trait KeyspaceHost<KS: SafeKeyspace> =
        StorageV1 + KeySpaceLoader<KeySpace = KS::Live>;
}

impl<KS: KeySpace> SafeKeyspace for SnapshottedKeySpace<KS> {
    type Live = KS;

    fn checkpoint(
        &mut self,
        loader: &mut impl KeySpaceLoader<KeySpace = KS>,
    ) -> Result<(), SnapshotError> {
        self.open_frame(loader)
    }

    fn resume(
        &mut self,
        loader: &mut impl KeySpaceLoader<KeySpace = KS>,
    ) -> Result<(), SnapshotError> {
        let frame = loader.load_or_create(self.frame_name(self.frames.len())?)?;
        self.frames.push(frame);
        Ok(())
    }

    fn depth(&self) -> usize {
        self.frames.len()
    }

    fn commit_inner(&mut self) -> Result<(), SnapshotError> {
        self.close_frame(true)
    }

    fn revert_inner(&mut self) -> Result<(), SnapshotError> {
        self.close_frame(false)
    }
}

/// Forwards to the borrowed stack: a borrow is the same transaction.
impl<S: SafeKeyspace> SafeKeyspace for &mut S {
    type Live = S::Live;

    fn checkpoint(
        &mut self,
        loader: &mut impl KeySpaceLoader<KeySpace = Self::Live>,
    ) -> Result<(), SnapshotError> {
        (**self).checkpoint(loader)
    }

    fn resume(
        &mut self,
        loader: &mut impl KeySpaceLoader<KeySpace = Self::Live>,
    ) -> Result<(), SnapshotError> {
        (**self).resume(loader)
    }

    fn depth(&self) -> usize {
        (**self).depth()
    }

    fn commit_inner(&mut self) -> Result<(), SnapshotError> {
        (**self).commit_inner()
    }

    fn revert_inner(&mut self) -> Result<(), SnapshotError> {
        (**self).revert_inner()
    }
}

/// Delegates to the innermost working copy, or to the durable root when the
/// stack is empty.
impl<KS: KeySpace> KeySpace for SnapshottedKeySpace<KS> {
    /// Returns the durable root's name, at every depth. The keys of an open
    /// frame resolve under that frame's copy, not under this name.
    fn name(&self) -> &Name {
        self.root.name()
    }

    fn get(&self, key: &Key) -> Option<Vec<u8>> {
        self.top().get(key)
    }

    fn read(&self, key: &Key, offset: usize, buffer: &mut [u8]) -> Option<usize> {
        self.top().read(key, offset, buffer)
    }

    fn set(
        &mut self,
        key: &Key,
        value: impl AsRef<[u8]>,
    ) -> Result<(), KeySpaceWriteError> {
        self.top_mut().set(key, value)
    }

    fn write(
        &mut self,
        key: &Key,
        offset: usize,
        data: impl AsRef<[u8]>,
    ) -> Result<usize, KeySpaceWriteError> {
        self.top_mut().write(key, offset, data)
    }

    fn value_length(&self, key: &Key) -> Option<usize> {
        self.top().value_length(key)
    }

    fn contains(&self, key: &Key) -> bool {
        self.top().contains(key)
    }

    fn delete(&mut self, key: &Key) -> bool {
        self.top_mut().delete(key)
    }

    fn clear(&mut self) {
        self.top_mut().clear()
    }

    /// Copies into the innermost frame's copy, which a close covers like any
    /// other write.
    fn copy_from(&mut self, other: &Self) {
        self.top_mut().copy_from(other.top())
    }

    /// Moves `other`'s innermost copy into `self`'s, emptying `other`'s. Each
    /// stack covers only its own root, so reverting the move as a whole needs
    /// an open frame on both.
    fn move_from(&mut self, other: &mut Self) {
        let source = other.top_mut();
        self.top_mut().move_from(source)
    }

    /// Returns the hash of the innermost working copy, so a block's state root
    /// covers the work its frame holds.
    fn hash(&self) -> Vec<u8> {
        self.top().hash()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::runtime::MockKernelHost;
    use tezos_smart_rollup_keyspace::MAX_KEYSPACE_NAME_SIZE;

    /// A safe root, addressed by keyspace name.
    const ROOT_A: &str = "/evm/world_state";
    const ROOT_B: &str = "/tez/tez_accounts";

    fn root_a() -> Name {
        ROOT_A.parse().unwrap()
    }

    fn root_b() -> Name {
        ROOT_B.parse().unwrap()
    }

    fn key(k: &[u8]) -> Key {
        Key::from_bytes(k).unwrap()
    }

    /// Read `k` in the working copy `name`, once its handle has been released.
    fn read_frame(host: &mut MockKernelHost, name: Name, k: &[u8]) -> Option<Vec<u8>> {
        let ks = host.load_or_create(name).unwrap();
        ks.get(&key(k))
    }

    /// ROOT_A's working copy at `depth`. The exact name format is pinned by
    /// `frame_name_keys_by_depth`.
    fn frame_a(depth: FrameNumber) -> Name {
        frame_name(&root_a(), depth).unwrap()
    }

    /// ROOT_B's working copy at `depth`.
    fn frame_b(depth: FrameNumber) -> Name {
        frame_name(&root_b(), depth).unwrap()
    }

    /// Take `root` under control and open the block frame.
    fn open_over<KS: KeySpace>(
        loader: &mut impl KeySpaceLoader<KeySpace = KS>,
        root: KS,
    ) -> SnapshottedKeySpace<KS> {
        let mut snapshot = SnapshottedKeySpace::new(root).unwrap();
        snapshot.checkpoint(loader).unwrap();
        snapshot
    }

    /// Close every frame above `scope`, as a consumer scope does on exit.
    fn close_down_to(
        snapshot: &mut impl SafeKeyspace,
        scope: usize,
        keep: bool,
    ) -> Result<(), SnapshotError> {
        while snapshot.depth() > scope {
            if keep {
                snapshot.commit_inner()?;
            } else {
                snapshot.revert_inner()?;
            }
        }
        Ok(())
    }

    // ----- Naming -----

    #[test]
    fn frame_name_keys_by_depth() {
        let root: Name = "/tez/tez_accounts".parse().unwrap();
        // Each copy is named by its depth, zero-padded to a fixed width.
        assert_eq!(
            frame_name(&root, 0).unwrap().as_ref(),
            "/__snapshot/frame/00000000/tez/tez_accounts"
        );
        assert_eq!(
            frame_name(&root, 1).unwrap().as_ref(),
            "/__snapshot/frame/00000001/tez/tez_accounts"
        );
        assert_eq!(
            frame_name(&root, 10).unwrap().as_ref(),
            "/__snapshot/frame/0000000a/tez/tez_accounts"
        );
    }

    #[test]
    fn a_frame_number_never_eats_into_its_root() {
        let root = root_b();
        let at_zero = frame_name(&root, 0).unwrap();
        // Whatever a number takes to write, it takes the same room in the name.
        for depth in [1, 9, 10, 0xff, FrameNumber::MAX] {
            let name = frame_name(&root, depth).unwrap();
            assert_ne!(name, at_zero);
            assert_eq!(name.as_ref().len(), at_zero.as_ref().len());
        }
    }

    /// A `usize` wider than a frame number only exists off the kernel target.
    #[test]
    #[cfg(target_pointer_width = "64")]
    fn a_depth_past_a_frame_number_has_no_name() {
        assert_eq!(
            frame_number(FrameNumber::MAX as usize + 1),
            Err(SnapshotError::TooManyFrames)
        );
    }

    #[test]
    fn a_frame_is_named_out_of_its_root() {
        let root = root_b();
        let frame = frame_name(&root, 0).unwrap();
        // The copy sits under its own prefix, so no key of the root it covers
        // can ever address it, and no depth can address another root's copy.
        assert!(frame.as_ref().starts_with(FRAME_PREFIX));
        assert!(!frame.as_ref().starts_with(root.as_ref()));
        assert_ne!(frame, frame_name(&root_a(), 0).unwrap());
    }

    /// A root of `N` bytes: a slash and then filler.
    fn root_of<const N: usize>() -> Name {
        let mut root = [b'a'; N];
        root[0] = b'/';
        std::str::from_utf8(&root).unwrap().parse().unwrap()
    }

    /// What a frame name spends before its root: the prefix, the separator and
    /// the number.
    const FRAME_NAME_OVERHEAD: usize =
        FRAME_PREFIX.len() + "/".len() + FRAME_NUMBER_HEX_DIGITS;

    #[test]
    fn a_root_whose_frames_have_no_name_is_refused() {
        let mut host = MockKernelHost::default();
        // One byte more than the copies leave room for.
        let root = root_of::<{ MAX_KEYSPACE_NAME_SIZE - FRAME_NAME_OVERHEAD + 1 }>();
        assert!(frame_name(&root, 0).is_err());
        let live = host.load_or_create(root).unwrap();

        // Refused when the root is taken under control, not at the first
        // checkpoint that would have tried to copy it.
        assert!(matches!(
            SnapshottedKeySpace::new(live),
            Err(SnapshotError::InvalidName(NameError::NameTooLong))
        ));
    }

    #[test]
    fn a_root_that_starts_opens_frames_at_every_depth() {
        let mut host = MockKernelHost::default();
        // The longest root whose copies still have names.
        let root = root_of::<{ MAX_KEYSPACE_NAME_SIZE - FRAME_NAME_OVERHEAD }>();
        let live = host.load_or_create(root).unwrap();
        let mut snapshot = SnapshottedKeySpace::new(live).unwrap();

        // Deeper than one digit, on a root with no byte to spare.
        for _ in 0..12 {
            snapshot.checkpoint(&mut host).unwrap();
        }
        assert_eq!(snapshot.depth(), 12);
    }

    // ----- The root is only written by a commit -----

    #[test]
    fn an_open_frame_keeps_its_writes_off_the_root() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let mut snapshot = open_over(&mut host, live);
        snapshot.set(&key(b"/balance"), b"updated").unwrap();
        snapshot.set(&key(b"/new"), b"value").unwrap();

        // The caller sees its own writes.
        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"updated".to_vec()));
        // The root does not see them yet.
        assert_eq!(
            snapshot.root().get(&key(b"/balance")),
            Some(b"initial".to_vec())
        );
        assert_eq!(snapshot.root().get(&key(b"/new")), None);
    }

    #[test]
    fn a_commit_hands_the_writes_down_to_the_root() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let mut snapshot = open_over(&mut host, live);
        snapshot.set(&key(b"/balance"), b"updated").unwrap();

        snapshot.commit_inner().unwrap();

        assert_eq!(
            snapshot.root().get(&key(b"/balance")),
            Some(b"updated".to_vec())
        );
        // The copy is emptied, not left in storage.
        drop(snapshot);
        assert_eq!(read_frame(&mut host, frame_a(0), b"/balance"), None);
    }

    #[test]
    fn a_nested_commit_stops_at_the_frame_below() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let mut snapshot = open_over(&mut host, live);
        snapshot.checkpoint(&mut host).unwrap();
        snapshot.set(&key(b"/balance"), b"updated").unwrap();

        snapshot.commit_inner().unwrap();

        // Accepted by the frame below, which has yet to close.
        assert_eq!(snapshot.depth(), 1);
        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"updated".to_vec()));
        assert_eq!(
            snapshot.root().get(&key(b"/balance")),
            Some(b"initial".to_vec())
        );
    }

    #[test]
    fn a_frame_reads_through_to_the_root() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let mut snapshot = open_over(&mut host, live);
        // A key no frame ever wrote is still readable, at every depth.
        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"initial".to_vec()));
        snapshot.checkpoint(&mut host).unwrap();
        snapshot.checkpoint(&mut host).unwrap();
        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"initial".to_vec()));
    }

    #[test]
    fn with_no_frame_open_writes_reach_the_root() {
        let mut host = MockKernelHost::default();
        let live = host.load_or_create(root_a()).unwrap();
        let mut snapshot = SnapshottedKeySpace::new(live).unwrap();

        // No transaction is open, so there is nothing to hold the write back.
        // `/base` is kept this way on purpose.
        snapshot.set(&key(b"/blueprint"), b"stored").unwrap();

        assert_eq!(snapshot.depth(), 0);
        assert_eq!(
            snapshot.root().get(&key(b"/blueprint")),
            Some(b"stored".to_vec())
        );
    }

    #[test]
    fn a_run_that_never_commits_leaves_the_root_untouched() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        // A run the PVM cuts short: the frames are left open, nothing closes.
        {
            let mut snapshot = open_over(&mut host, live);
            snapshot.checkpoint(&mut host).unwrap();
            snapshot.set(&key(b"/balance"), b"half-written").unwrap();
        }

        let live = host.load_or_create(root_a()).unwrap();
        assert_eq!(live.get(&key(b"/balance")), Some(b"initial".to_vec()));
    }

    #[test]
    fn a_checkpoint_overwrites_a_copy_an_earlier_run_left() {
        let mut host = MockKernelHost::default();
        // Leave garbage at depth 0 and release the handle.
        {
            let mut stale = host.load_or_create(frame_a(0)).unwrap();
            stale.set(&key(b"/stale"), b"garbage").unwrap();
        }

        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let mut snapshot = open_over(&mut host, live);

        // The copy is filled from the root, not merged into what stood there.
        assert_eq!(snapshot.get(&key(b"/stale")), None);
        snapshot.commit_inner().unwrap();
        assert_eq!(snapshot.root().get(&key(b"/stale")), None);
    }

    // ----- Transaction level -----

    #[test]
    fn commit_inner_keeps_frame_writes() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let mut snapshot = open_over(&mut host, live);

        // Write through the snapshot, as block execution does.
        snapshot.set(&key(b"/balance"), b"updated").unwrap();
        snapshot.set(&key(b"/new"), b"value").unwrap();

        snapshot.commit_inner().unwrap();

        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"updated".to_vec()));
        assert_eq!(snapshot.get(&key(b"/new")), Some(b"value".to_vec()));
    }

    #[test]
    fn revert_inner_restores_pre_frame_state() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let mut snapshot = open_over(&mut host, live);

        snapshot.set(&key(b"/balance"), b"updated").unwrap();
        snapshot.set(&key(b"/new"), b"value").unwrap();

        snapshot.revert_inner().unwrap();

        // Back to the state the frame opened at.
        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"initial".to_vec()));
        assert_eq!(snapshot.get(&key(b"/new")), None);
    }

    #[test]
    fn revert_inner_clears_root_that_started_empty() {
        let mut host = MockKernelHost::default();
        let live = host.load_or_create(root_a()).unwrap();
        // ROOT_A is empty when the frame opens.
        let mut snapshot = open_over(&mut host, live);

        snapshot.set(&key(b"/created"), b"during-block").unwrap();

        snapshot.revert_inner().unwrap();

        // A key created inside the frame is gone.
        assert_eq!(snapshot.get(&key(b"/created")), None);
    }

    #[test]
    fn a_delete_inside_a_frame_is_revertible() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let mut snapshot = open_over(&mut host, live);

        // A key the frame never wrote, only removed.
        assert!(snapshot.delete(&key(b"/balance")));
        assert_eq!(snapshot.get(&key(b"/balance")), None);

        snapshot.revert_inner().unwrap();

        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"initial".to_vec()));
    }

    #[test]
    fn a_delete_inside_a_frame_reaches_the_root_on_commit() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();
        live.set(&key(b"/nonce"), b"7").unwrap();

        let mut snapshot = open_over(&mut host, live);
        assert!(snapshot.delete(&key(b"/balance")));

        snapshot.commit_inner().unwrap();

        // The commit replaces the root's content wholesale, so a delete made
        // inside the frame reaches the root too.
        assert_eq!(snapshot.root().get(&key(b"/balance")), None);
        assert_eq!(snapshot.root().get(&key(b"/nonce")), Some(b"7".to_vec()));
    }

    #[test]
    fn clear_inside_a_frame_is_revertible() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let mut snapshot = open_over(&mut host, live);

        snapshot.clear();
        assert_eq!(snapshot.get(&key(b"/balance")), None);
        // Only the copy was emptied.
        assert_eq!(
            snapshot.root().get(&key(b"/balance")),
            Some(b"initial".to_vec())
        );

        snapshot.revert_inner().unwrap();

        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"initial".to_vec()));
    }

    #[test]
    fn two_phase_keeps_validation_drops_application() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"100").unwrap();

        let mut snapshot = open_over(&mut host, live);

        // As validate_and_apply_operation does: commit the validation, revert
        // the application.
        snapshot.checkpoint(&mut host).unwrap();
        snapshot.set(&key(b"/balance"), b"90").unwrap();
        snapshot.commit_inner().unwrap();

        snapshot.checkpoint(&mut host).unwrap();
        snapshot.set(&key(b"/balance"), b"0").unwrap();
        snapshot.set(&key(b"/applied"), b"yes").unwrap();
        snapshot.revert_inner().unwrap();

        // The fee the validation debited survives, the application does not.
        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"90".to_vec()));
        assert_eq!(snapshot.get(&key(b"/applied")), None);
    }

    #[test]
    fn closing_a_scope_absorbs_a_checkpoint_left_open() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let mut snapshot = open_over(&mut host, live);
        let scope = snapshot.depth();

        // A callee opens a frame and never closes it.
        snapshot.checkpoint(&mut host).unwrap();
        snapshot.set(&key(b"/balance"), b"updated").unwrap();

        close_down_to(&mut snapshot, scope, false).unwrap();

        assert_eq!(snapshot.depth(), scope);
        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"initial".to_vec()));
    }

    #[test]
    fn accepting_a_scope_absorbs_a_checkpoint_left_open() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let mut snapshot = open_over(&mut host, live);
        let scope = snapshot.depth();

        snapshot.checkpoint(&mut host).unwrap();
        snapshot.set(&key(b"/balance"), b"updated").unwrap();

        close_down_to(&mut snapshot, scope, true).unwrap();

        assert_eq!(snapshot.depth(), scope);
        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"updated".to_vec()));
    }

    #[test]
    fn a_scope_already_at_its_depth_closes_nothing() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let mut snapshot = open_over(&mut host, live);
        let scope = snapshot.depth();
        snapshot.set(&key(b"/balance"), b"updated").unwrap();

        // A second close at the same depth must not eat the frame below.
        close_down_to(&mut snapshot, scope, false).unwrap();

        assert_eq!(snapshot.depth(), scope);
        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"updated".to_vec()));
    }

    #[test]
    fn nested_checkpoints_roll_back_independently() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/counter"), b"0").unwrap();

        let mut snapshot = open_over(&mut host, live);

        snapshot.checkpoint(&mut host).unwrap();
        snapshot.set(&key(b"/counter"), b"1").unwrap();
        snapshot.checkpoint(&mut host).unwrap();
        snapshot.set(&key(b"/counter"), b"2").unwrap();

        snapshot.revert_inner().unwrap();
        assert_eq!(snapshot.get(&key(b"/counter")), Some(b"1".to_vec()));

        snapshot.revert_inner().unwrap();
        assert_eq!(snapshot.get(&key(b"/counter")), Some(b"0".to_vec()));
    }

    #[test]
    fn a_nested_frame_is_disjoint_from_depth_zero() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"pre-block").unwrap();

        let mut snapshot = open_over(&mut host, live);
        snapshot.set(&key(b"/balance"), b"mid-block").unwrap();

        snapshot.checkpoint(&mut host).unwrap();
        snapshot.set(&key(b"/balance"), b"in-transaction").unwrap();
        snapshot.revert_inner().unwrap();

        // The nested revert lands on the block's state, not on the root's.
        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"mid-block".to_vec()));
        assert_eq!(
            snapshot.root().get(&key(b"/balance")),
            Some(b"pre-block".to_vec())
        );
    }

    #[test]
    fn closing_when_idle_is_refused() {
        let mut host = MockKernelHost::default();
        let live = host.load_or_create(root_a()).unwrap();
        let mut snapshot = SnapshottedKeySpace::new(live).unwrap();

        // The root is not a frame: there is nothing to close.
        assert_eq!(snapshot.commit_inner(), Err(SnapshotError::NoOpenFrame));
        assert_eq!(snapshot.revert_inner(), Err(SnapshotError::NoOpenFrame));
    }

    #[test]
    fn a_scope_whose_frame_a_callee_took_closes_nothing() {
        let mut host = MockKernelHost::default();
        let live = host.load_or_create(root_a()).unwrap();
        let mut snapshot = open_over(&mut host, live);

        let scope = snapshot.depth();
        // A callee closes one frame too many, taking the scope's own.
        snapshot.revert_inner().unwrap();

        // The scope closes down to a depth it is already below: nothing left.
        close_down_to(&mut snapshot, scope, false).unwrap();
        assert_eq!(snapshot.depth(), 0);
    }

    #[test]
    fn closing_a_whole_stack_leaves_no_copy_behind() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        let mut snapshot = open_over(&mut host, live);
        snapshot.checkpoint(&mut host).unwrap();
        snapshot.checkpoint(&mut host).unwrap();
        snapshot.set(&key(b"/balance"), b"deep").unwrap();

        // Closing down to zero also closes the frames a callee left open.
        close_down_to(&mut snapshot, 0, false).unwrap();

        assert_eq!(snapshot.depth(), 0);
        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"initial".to_vec()));
        drop(snapshot);
        for depth in 0..3 {
            assert_eq!(read_frame(&mut host, frame_a(depth), b"/balance"), None);
        }
    }

    #[test]
    fn a_close_leaves_no_copy_behind() {
        let mut host = MockKernelHost::default();
        let live = host.load_or_create(root_a()).unwrap();
        let mut snapshot = open_over(&mut host, live);
        snapshot.set(&key(b"/written"), b"value").unwrap();

        snapshot.revert_inner().unwrap();
        drop(snapshot);

        // A reverted copy is emptied rather than left sitting in storage.
        assert_eq!(read_frame(&mut host, frame_a(0), b"/written"), None);
    }

    // ----- KeySpace delegation -----

    #[test]
    fn accessors_behave_the_same_on_a_transactional_keyspace() {
        fn exercise(ks: &mut impl KeySpace) {
            ks.set(&key(b"/probe"), b"value").unwrap();
            assert!(ks.contains(&key(b"/probe")));
            assert_eq!(ks.value_length(&key(b"/probe")), Some(5));
            assert_eq!(ks.get(&key(b"/probe")), Some(b"value".to_vec()));
            assert_eq!(ks.write(&key(b"/probe"), 0, b"VALUE").unwrap(), 5);
            assert_eq!(ks.get(&key(b"/probe")), Some(b"VALUE".to_vec()));
            assert!(ks.delete(&key(b"/probe")));
            assert!(!ks.contains(&key(b"/probe")));
        }

        let mut host = MockKernelHost::default();
        let mut plain = host.load_or_create(root_b()).unwrap();
        exercise(&mut plain);
        drop(plain);

        let live = host.load_or_create(root_a()).unwrap();
        let mut snapshot = open_over(&mut host, live);
        exercise(&mut snapshot);

        // And what an accessor wrote is still covered by the frame.
        snapshot.set(&key(b"/probe"), b"kept").unwrap();
        snapshot.revert_inner().unwrap();
        assert_eq!(snapshot.get(&key(b"/probe")), None);
    }

    #[test]
    fn the_name_is_the_root_at_every_depth() {
        let mut host = MockKernelHost::default();
        let live = host.load_or_create(root_a()).unwrap();
        let mut snapshot = SnapshottedKeySpace::new(live).unwrap();

        // The name stays the root's at every depth, whatever copy serves the
        // reads and writes.
        assert_eq!(snapshot.name(), &root_a());
        snapshot.checkpoint(&mut host).unwrap();
        assert_eq!(snapshot.name(), &root_a());
    }

    #[test]
    fn the_hash_follows_the_open_frame() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();
        let mut snapshot = SnapshottedKeySpace::new(live).unwrap();

        let at_root = snapshot.hash();
        snapshot.checkpoint(&mut host).unwrap();
        // A fresh copy holds the same state as the layer it covers.
        assert_eq!(snapshot.hash(), at_root);

        snapshot.set(&key(b"/balance"), b"updated").unwrap();
        // A block's state root commits to the work its frame holds, not to the
        // root that work has yet to reach.
        assert_ne!(snapshot.hash(), at_root);
        assert_eq!(snapshot.root().hash(), at_root);
    }

    // ----- Across a reboot -----

    #[test]
    fn resume_takes_back_the_frame_a_reboot_left() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        // A run that yields with the block frame open.
        {
            let mut snapshot = open_over(&mut host, live);
            snapshot.set(&key(b"/balance"), b"mid-block").unwrap();
        }

        // The next run reattaches instead of opening a new frame.
        let live = host.load_or_create(root_a()).unwrap();
        let mut snapshot = SnapshottedKeySpace::new(live).unwrap();
        snapshot.resume(&mut host).unwrap();

        assert_eq!(snapshot.depth(), 1);
        // The copy comes back as it stood, never copied over.
        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"mid-block".to_vec()));
        assert_eq!(
            snapshot.root().get(&key(b"/balance")),
            Some(b"initial".to_vec())
        );
    }

    #[test]
    fn resume_takes_back_only_the_outermost_copy() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"pre-block").unwrap();

        // The PVM cuts a run that had a transaction frame open in the block.
        {
            let mut snapshot = open_over(&mut host, live);
            snapshot.set(&key(b"/balance"), b"block").unwrap();
            snapshot.checkpoint(&mut host).unwrap();
            snapshot.set(&key(b"/balance"), b"mid-tx").unwrap();
        }

        let live = host.load_or_create(root_a()).unwrap();
        let mut snapshot = SnapshottedKeySpace::new(live).unwrap();
        snapshot.resume(&mut host).unwrap();

        // The block frame comes back without the unfinished transaction's
        // writes: only depth 0 is resumed.
        assert_eq!(snapshot.depth(), 1);
        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"block".to_vec()));
        snapshot.revert_inner().unwrap();
        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"pre-block".to_vec()));
    }

    #[test]
    fn resume_then_commit_keeps_the_accumulated_work() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        {
            let mut snapshot = open_over(&mut host, live);
            snapshot.set(&key(b"/first"), b"tx").unwrap();
        }

        let live = host.load_or_create(root_a()).unwrap();
        let mut snapshot = SnapshottedKeySpace::new(live).unwrap();
        snapshot.resume(&mut host).unwrap();
        snapshot.set(&key(b"/second"), b"tx").unwrap();
        snapshot.commit_inner().unwrap();

        // Both runs' work reaches the root together.
        assert_eq!(snapshot.root().get(&key(b"/first")), Some(b"tx".to_vec()));
        assert_eq!(snapshot.root().get(&key(b"/second")), Some(b"tx".to_vec()));
    }

    #[test]
    fn resume_then_revert_drops_the_whole_block() {
        let mut host = MockKernelHost::default();
        let mut live = host.load_or_create(root_a()).unwrap();
        live.set(&key(b"/balance"), b"initial").unwrap();

        {
            let mut snapshot = open_over(&mut host, live);
            snapshot.set(&key(b"/balance"), b"mid-block").unwrap();
        }

        let live = host.load_or_create(root_a()).unwrap();
        let mut snapshot = SnapshottedKeySpace::new(live).unwrap();
        snapshot.resume(&mut host).unwrap();
        snapshot.set(&key(b"/balance"), b"later-still").unwrap();
        snapshot.revert_inner().unwrap();

        // The revert drops the whole block: both runs' writes.
        assert_eq!(snapshot.depth(), 0);
        assert_eq!(snapshot.get(&key(b"/balance")), Some(b"initial".to_vec()));
    }

    #[test]
    fn two_roots_at_the_same_depth_do_not_alias() {
        let mut host = MockKernelHost::default();
        let live_a = host.load_or_create(root_a()).unwrap();
        let live_b = host.load_or_create(root_b()).unwrap();

        let mut a = open_over(&mut host, live_a);
        let mut b = open_over(&mut host, live_b);

        a.set(&key(b"/probe"), b"from-a").unwrap();
        b.set(&key(b"/probe"), b"from-b").unwrap();

        // Same depth, distinct copies.
        assert_ne!(frame_a(0), frame_b(0));
        assert_eq!(a.get(&key(b"/probe")), Some(b"from-a".to_vec()));
        assert_eq!(b.get(&key(b"/probe")), Some(b"from-b".to_vec()));

        // And one root's close says nothing about the other's.
        a.revert_inner().unwrap();
        assert_eq!(a.get(&key(b"/probe")), None);
        assert_eq!(b.get(&key(b"/probe")), Some(b"from-b".to_vec()));
    }
}
