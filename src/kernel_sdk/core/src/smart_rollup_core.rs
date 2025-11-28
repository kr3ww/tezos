// SPDX-FileCopyrightText: 2022-2024 TriliTech <contact@trili.tech>
// SPDX-FileCopyrightText: 2023 Marigold <contact@marigold.dev>
// SPDX-FileCopyrightText: 2022-2023 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! Definition of the `smart_rollup_core` host functions.
//!
//! Links directly to the module provided by the smart rollup system, when
//! targetting `wasm32-unknown-unknown`.

/// Wrapper trait for `smart_rollup_core` host functions.
///
/// Parameterised by `&self` - note that while
/// these function may cause side effects, they are unsafe to call.
///
/// While [`RollupHost`] is the implementor used when running in a smart-rollup,
/// alternative hosts can be used - for example in unit tests.
///
/// # Safety
/// The caller should take care to give correct buffer sizes, pointers, and
/// path-encodings.  See safety notes on each method for more details.
///
/// # Error handling
/// Most functions in *SmartRollupCore* return `i32`. When used correctly, this
/// result will tend to be positive (for example to represent the number of
/// bytes read/written to/from memory.)
///
/// There may be situtations where a host function does return an error (for
/// example `store_read` on a non-existent value would return an error). As
/// a result, you should be careful to check for possible errors after calling
/// host functions.
///
/// A full list of error codes is given in the [top-level](./lib.rs).
///
/// [`RollupHost`]: crate::rollup_host::RollupHost
#[cfg_attr(feature = "mock-core-trait", mockall::automock)]
pub unsafe trait SmartRollupCore {
    /// If `/input/consumed >= /input/bytes`, return `0`.
    ///
    /// Otherwise:
    /// - Fills the given buffer with up to `max_bytes` and returns actual
    ///   number written.
    /// - Sets the `level` and `id` of the message to `message_info`.
    ///
    /// # Safety
    /// - `message_info` must all be valid pointer to a `ReadInputMessageInfo`.
    /// - `dst` must point to a mutable slice of bytes with `capacity >= max_bytes`.
    ///
    /// If `return > 0`, the `message_info` & `dst` are guaranteed to be initialised.
    unsafe fn read_input(
        &self,
        message_info: *mut ReadInputMessageInfo,
        dst: *mut u8,
        max_bytes: usize,
    ) -> i32;

    /// Write the given number of bytes to output.
    ///
    /// Returns [`INPUT_OUTPUT_TOO_LARGE`] if output size is greater than
    /// [`MAX_OUTPUT_SIZE`].
    ///
    /// [`INPUT_OUTPUT_TOO_LARGE`]: crate::INPUT_OUTPUT_TOO_LARGE
    /// [`MAX_OUTPUT_SIZE`]: crate::MAX_OUTPUT_SIZE
    ///
    /// # Safety
    /// - `src` must be a ptr to an initialised slice of bytes.
    /// - `num_bytes` must be the length of that slice.
    unsafe fn write_output(&self, src: *const u8, num_bytes: usize) -> i32;

    /// Write the given number of bytes to the debug log.
    ///
    /// # Safety
    /// - `src` must be a ptr to an initialised slice of bytes.
    /// - `num_bytes` must be the length of that slice.
    unsafe fn write_debug(&self, src: *const u8, num_bytes: usize);

    /// Return whether the given path exists in durable storage.
    ///
    /// # Safety
    /// - `path` must be a ptr to a correctly path-encoded slice of bytes.
    /// - `path_len` must be the length of that slice.
    unsafe fn store_has(&self, path: *const u8, path_len: usize) -> i32;

    /// Read up to `num_bytes` bytes from the value at `path` into memory.
    ///
    /// Returns the number of bytes copied to memory. The bytes read from storage begin
    /// at `offset`.
    ///
    /// # Safety
    /// - `path` must be a ptr to a correctly path-encoded slice of bytes.
    /// - `path_len` must be the length of that slice.
    /// - `dst` must point to a mutable slice of bytes with `capacity >= max_bytes`.
    unsafe fn store_read(
        &self,
        path: *const u8,
        path_len: usize,
        offset: usize,
        dst: *mut u8,
        max_bytes: usize,
    ) -> i32;

    /// Write the given number of bytes from memory to the given key, starting at `offset`.
    ///
    /// Returns [`INPUT_OUTPUT_TOO_LARGE`] if output size is greater than
    /// [`MAX_FILE_CHUNK_SIZE`].
    ///
    /// [`INPUT_OUTPUT_TOO_LARGE`]: crate::INPUT_OUTPUT_TOO_LARGE
    /// [`MAX_FILE_CHUNK_SIZE`]: crate::MAX_FILE_CHUNK_SIZE
    ///
    /// # Safety
    /// - `path` must be a ptr to a correctly path-encoded slice of bytes.
    /// - `path_len` must be the length of that slice.
    /// - `dst` must point to a slice of bytes with `length >= num_bytes`.
    unsafe fn store_write(
        &self,
        path: *const u8,
        path_len: usize,
        offset: usize,
        src: *const u8,
        num_bytes: usize,
    ) -> i32;

    /// Delete the value and/or subkeys of `path` from storage.
    ///
    /// # Safety
    /// - `path` must be a ptr to a correctly path-encoded slice of bytes.
    /// - `len` must be the length of that slice.
    unsafe fn store_delete(&self, path: *const u8, len: usize) -> i32;

    /// Delete the value of `path` from storage.
    ///
    /// # Safety
    /// - `path` must be a ptr to a correctly path-encoded slice of bytes.
    /// - `len` must be the length of that slice.
    unsafe fn store_delete_value(&self, path: *const u8, len: usize) -> i32;

    /// Get the number of subkeys of the prefix given by `path`.
    ///
    /// # Safety
    /// - `path` must be a ptr to a correctly path-encoded slice of bytes.
    /// - `path_len` must be the length of that slice.
    unsafe fn store_list_size(&self, path: *const u8, path_len: usize) -> i64;

    /// Moves the value and/or subkeys of `from_path` to `to_path`.
    ///
    /// Overwrites the destination, if it already exists.
    ///
    /// e.g. if we have a store with `/x/y/z` containing a value
    /// `store_move /x/y /a/b`
    /// results in a store with `/a/b/z` as a location with a value
    /// (location `/x/y/z` will hold no value after the call to
    /// `store_move`).
    ///
    /// # Safety
    /// - `from_path` and `to_path` must be pointers to correctly path encoded slices
    ///   bytes.
    /// - `from_path_len` and `to_path_len` must be length of those slices respectively.
    unsafe fn store_move(
        &self,
        from_path: *const u8,
        from_path_len: usize,
        to_path: *const u8,
        to_path_len: usize,
    ) -> i32;

    /// Copies the value and/or subkeys of `from_path` to `to_path`.
    ///
    /// Overwrites the destination, if it already exists.
    ///
    /// e.g. if we have a store with `/x/y/z` containing a value
    /// `store_copy /x/y /a/b`
    /// results in a store with `/x/y/z; /a/b/z` as locations with values.
    ///
    /// # Safety
    /// - `from_path` and `to_path` must be pointers to correctly path encoded slices
    ///   bytes.
    /// - `from_path_len` and `to_path_len` must be length of those slices respectively.
    unsafe fn store_copy(
        &self,
        from_path: *const u8,
        from_path_len: usize,
        to_path: *const u8,
        to_path_len: usize,
    ) -> i32;

    /// Loads the preimage of a given hash of size `PREIMAGE_HASH_BYTES` in memory.
    /// If the preimage is larger than `max_bytes`, its contents is trimmed.
    ///
    /// # Safety
    /// - `hash_addr` must be a ptr to a slice containing a hash.
    /// - `hash_len` must be the length of the slice.
    /// - `destination_addr `must point to a mutable slice of bytes with
    ///   `capacity >= max_size`.
    unsafe fn reveal_preimage(
        &self,
        hash_addr: *const u8,
        hash_len: usize,
        destination_addr: *mut u8,
        max_bytes: usize,
    ) -> i32;

    /// Return the size (in bytes) of the value stored at `path`.
    ///
    /// # Safety
    /// - `path` must be a ptr to a correctly path-encoded slice of bytes.
    /// - `path_len` must be the length of that slice.
    unsafe fn store_value_size(&self, path: *const u8, path_len: usize) -> i32;

    /// Loads the 24-byte metedata (20-byte address of the rollup followed by the 4-byte
    /// origination level) into memory.
    ///
    /// Returns the size of data read (will always be 24).
    ///
    /// # Safety
    /// - `destination_addr` must point to a mutable slice of bytes with
    ///   `capacity >= max_bytes`
    unsafe fn reveal_metadata(&self, destination_addr: *mut u8, max_bytes: usize) -> i32;

    /// Loads the result of a raw reveal request to memory.
    /// If the preimage is larger than `max_bytes`, its contents is trimmed.
    ///
    /// Returns the size of the data loaded in memory.
    ///
    /// # Safety
    /// - `payload_addr` must be a ptr to a slice containing a hash.
    /// - `payload_len` must be the length of the slice.
    /// - `destination_addr `must point to a mutable slice of bytes with
    ///   `capacity >= max_bytes`.
    unsafe fn reveal(
        &self,
        payload_addr: *const u8,
        payload_len: usize,
        destination_addr: *mut u8,
        max_bytes: usize,
    ) -> i32;

    #[cfg(feature = "experimental-storage-v2")]
    /// Get the current size of the registry, which is the number of databases currently
    /// allocated. Database IDs up to the registry size are currently valid.
    fn registry_size(&self) -> usize;

    #[cfg(feature = "experimental-storage-v2")]
    /// Resize the registry. Depending on the given size, this results in either deleting
    /// existing databases or allocating new databases.
    fn registry_resize(&self, new_size: usize);

    #[cfg(feature = "experimental-storage-v2")]
    /// Check if the database contains the given key.
    /// This function does not fail if the `db` database does not exist or if
    /// the key is larger than [`MAX_STORE_V2_KEY_SIZE`], returning false instead.
    ///
    /// [`MAX_STORE_V2_KEY_SIZE`]: crate::MAX_STORE_V2_KEY_SIZE
    ///
    /// # Safety
    /// - `key` must point to a slice of bytes of length `key_len`
    unsafe fn database_contains(&self, db: usize, key: *const u8, key_len: usize)
        -> bool;

    #[cfg(feature = "experimental-storage-v2")]
    /// Read a portion of the value associated with a key from the database.
    /// At most `max_bytes` of the value are read, starting at `offset`, and
    /// written to `data`.
    ///
    /// Can fail if:
    /// - the `db` database does not exist
    /// - `key` is larger than [`MAX_STORE_V2_KEY_SIZE`]
    /// - `key` does not exist in the database
    /// - `offset` is larger than the length of the value associated with `key` in the database
    ///
    /// [`MAX_STORE_V2_KEY_SIZE`]: crate::MAX_STORE_V2_KEY_SIZE
    ///
    /// # Safety
    /// - `key` must point to a slice of bytes of length `key_len`
    /// - `data` must point to a mutable slice of bytes of length at least `max_bytes`
    unsafe fn database_read(
        &self,
        db: usize,
        key: *const u8,
        key_len: usize,
        offset: usize,
        data: *mut u8,
        max_bytes: usize,
    ) -> i32;

    #[cfg(feature = "experimental-storage-v2")]
    /// Write `len` bytes to the database at the given `key`, starting at `offset`.
    /// Zero-sized data can be written to a key. The zero-sized key can be written to.
    ///
    /// Can fail if:
    /// - the `db` database does not exist
    /// - `key` is larger than [`MAX_STORE_V2_KEY_SIZE`]
    /// - `offset > 0` and `key` does not exist in the database
    /// - `offset` is larger than the length of the value associated with `key` in the database
    ///
    /// [`MAX_STORE_V2_KEY_SIZE`]: crate::MAX_STORE_V2_KEY_SIZE
    ///
    /// # Safety
    /// - `key` must point to a slice of bytes of length `key_len`
    /// - `data` must point to a slice of bytes of length at least `len`
    unsafe fn database_write(
        &self,
        db: usize,
        key: *const u8,
        key_len: usize,
        offset: usize,
        data: *const u8,
        len: usize,
    ) -> i32;

    #[cfg(feature = "experimental-storage-v2")]
    /// Delete a key-value association from the database.
    ///
    /// Can fail if:
    /// - the `db` database does not exist
    /// - `key` is larger than [`MAX_STORE_V2_KEY_SIZE`]
    ///
    /// [`MAX_STORE_V2_KEY_SIZE`]: crate::MAX_STORE_V2_KEY_SIZE
    ///
    /// # Safety
    /// - `key` must point to a slice of bytes of length `key_len`
    unsafe fn database_delete(&self, db: usize, key: *const u8, key_len: usize) -> i32;

    #[cfg(feature = "experimental-storage-v2")]
    /// Get the length in bytes of the value associated with the given key.
    ///
    /// Can fail if:
    /// - the `db` database does not exist
    /// - `key` is larger than [`MAX_STORE_V2_KEY_SIZE`]
    /// - `key` does not exist in the database
    ///
    /// [`MAX_STORE_V2_KEY_SIZE`]: crate::MAX_STORE_V2_KEY_SIZE
    ///
    /// # Safety
    /// - `key` must point to a slice of bytes of length `key_len`
    unsafe fn database_value_length(
        &self,
        db: usize,
        key: *const u8,
        key_len: usize,
    ) -> i64;

    #[cfg(feature = "experimental-storage-v2")]
    /// Clear all key-value associations from the database.
    ///
    /// Can fail if the `db` database does not exist.
    fn database_clear(&self, db: usize) -> i32;

    #[cfg(feature = "experimental-storage-v2")]
    /// Replace all key-value associations in `to_db` with those from `from_db`.
    /// All key-value associations in `from_db` are removed.
    ///
    /// Can fail if:
    /// - the `from_db` database does not exist
    /// - the `to_db` database does not exist
    fn database_move(&self, from_db: usize, to_db: usize) -> i32;

    #[cfg(feature = "experimental-storage-v2")]
    /// Replace all key-value associations in `to_db` with those from `from_db`.
    /// The source database `from_db` is unmodified.
    ///
    /// Can fail if:
    /// - the `from_db` database does not exist
    /// - the `to_db` database does not exist
    fn database_copy(&self, from_db: usize, to_db: usize) -> i32;

    #[cfg(feature = "experimental-storage-v2")]
    /// Get the hash representing the current state of the database.
    ///
    /// Can fail if the `db` database does not exist.
    ///
    /// # Safety
    /// - `hash` must point to a mutable slice of bytes of length
    ///   at least [`STORE_V2_HASH_SIZE`]
    ///
    /// [`STORE_V2_HASH_SIZE`]: crate::STORE_V2_HASH_SIZE
    unsafe fn database_hash(&self, db: usize, hash: *mut u8) -> i32;
}

/// Information about message level & id.
#[repr(C)]
pub struct ReadInputMessageInfo {
    /// The current inbox level.
    pub level: i32,
    /// The message id at the current level.
    pub id: i32,
}
