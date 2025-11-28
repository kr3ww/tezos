// SPDX-FileCopyrightText: 2022-2024 TriliTech <contact@trili.tech>
// SPDX-FileCopyrightText: 2023 Marigold <contact@marigold.dev>
// SPDX-FileCopyrightText: 2022-2023 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use crate::smart_rollup_core::ReadInputMessageInfo;

#[link(wasm_import_module = "smart_rollup_core")]
extern "C" {
    pub(super) fn read_input(
        message_info: *mut ReadInputMessageInfo,
        dst: *mut u8,
        max_bytes: usize,
    ) -> i32;

    pub(super) fn write_output(src: *const u8, num_bytes: usize) -> i32;

    pub fn write_debug(src: *const u8, num_bytes: usize);

    pub(super) fn store_has(path: *const u8, path_len: usize) -> i32;

    pub(super) fn store_read(
        path: *const u8,
        path_len: usize,
        offset: usize,
        dst: *mut u8,
        num_bytes: usize,
    ) -> i32;

    pub(super) fn store_write(
        path: *const u8,
        path_len: usize,
        offset: usize,
        src: *const u8,
        num_bytes: usize,
    ) -> i32;

    pub(super) fn store_delete(path: *const u8, path_len: usize) -> i32;

    pub(super) fn store_delete_value(path: *const u8, path_len: usize) -> i32;

    pub(super) fn store_list_size(path: *const u8, path_len: usize) -> i64;

    pub(super) fn store_move(
        from_path: *const u8,
        from_path_len: usize,
        to_path: *const u8,
        to_path_len: usize,
    ) -> i32;

    pub(super) fn store_copy(
        from_path: *const u8,
        from_path_len: usize,
        to_path: *const u8,
        to_path_len: usize,
    ) -> i32;

    pub(super) fn reveal_preimage(
        hash_addr: *const u8,
        hash_len: usize,
        destination_addr: *mut u8,
        max_bytes: usize,
    ) -> i32;

    pub(super) fn store_value_size(path: *const u8, path_len: usize) -> i32;

    pub(super) fn reveal_metadata(destination_addr: *mut u8, max_bytes: usize) -> i32;

    pub(super) fn reveal(
        payload_addr: *const u8,
        payload_len: usize,
        destination_addr: *mut u8,
        max_bytes: usize,
    ) -> i32;
}

#[cfg(feature = "experimental-storage-v2")]
pub(super) fn registry_size() -> usize {
    unimplemented!("TODO TZX-40: Wasm PVM exposes V2 storage host functions")
}

#[cfg(feature = "experimental-storage-v2")]
pub(super) fn registry_resize(_new_size: usize) {
    unimplemented!("TODO TZX-40: Wasm PVM exposes V2 storage host functions")
}

#[cfg(feature = "experimental-storage-v2")]
pub(super) unsafe fn database_contains(
    _db: usize,
    _key: *const u8,
    _key_len: usize,
) -> bool {
    unimplemented!("TODO TZX-40: Wasm PVM exposes V2 storage host functions")
}

#[cfg(feature = "experimental-storage-v2")]
pub(super) unsafe fn database_read(
    _db: usize,
    _key: *const u8,
    _key_len: usize,
    _offset: usize,
    _data: *mut u8,
    _max_bytes: usize,
) -> i32 {
    unimplemented!("TODO TZX-40: Wasm PVM exposes V2 storage host functions")
}

#[cfg(feature = "experimental-storage-v2")]
pub(super) unsafe fn database_write(
    _db: usize,
    _key: *const u8,
    _key_len: usize,
    _offset: usize,
    _data: *const u8,
    _len: usize,
) -> i32 {
    unimplemented!("TODO TZX-40: Wasm PVM exposes V2 storage host functions")
}

#[cfg(feature = "experimental-storage-v2")]
pub(super) unsafe fn database_delete(
    _db: usize,
    _key: *const u8,
    _key_len: usize,
) -> i32 {
    unimplemented!("TODO TZX-40: Wasm PVM exposes V2 storage host functions")
}

#[cfg(feature = "experimental-storage-v2")]
pub(super) unsafe fn database_value_length(
    _db: usize,
    _key: *const u8,
    _key_len: usize,
) -> i64 {
    unimplemented!("TODO TZX-40: Wasm PVM exposes V2 storage host functions")
}

#[cfg(feature = "experimental-storage-v2")]
pub(super) fn database_clear(_db: usize) -> i32 {
    unimplemented!("TODO TZX-40: Wasm PVM exposes V2 storage host functions")
}

#[cfg(feature = "experimental-storage-v2")]
pub(super) fn database_move(_from_db: usize, _to_db: usize) -> i32 {
    unimplemented!("TODO TZX-40: Wasm PVM exposes V2 storage host functions")
}

#[cfg(feature = "experimental-storage-v2")]
pub(super) fn database_copy(_from_db: usize, _to_db: usize) -> i32 {
    unimplemented!("TODO TZX-40: Wasm PVM exposes V2 storage host functions")
}

#[cfg(feature = "experimental-storage-v2")]
pub(super) unsafe fn database_hash(_db: usize, _hash: *mut u8) -> i32 {
    unimplemented!("TODO TZX-40: Wasm PVM exposes V2 storage host functions")
}
