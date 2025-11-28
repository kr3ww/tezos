// SPDX-FileCopyrightText: 2022-2024 TriliTech <contact@trili.tech>
// SPDX-FileCopyrightText: 2023 Marigold <contact@marigold.dev>
// SPDX-FileCopyrightText: 2022-2023 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

// TODO: RV-289: Etherlink uses `SmartRollupCore` on native target
// Etherlink uses Clippy which runs on the native target. When running natively, the fallback
// target will be used.

use crate::smart_rollup_core::ReadInputMessageInfo;

pub(super) unsafe fn read_input(
    _message_info: *mut ReadInputMessageInfo,
    _dst: *mut u8,
    _max_bytes: usize,
) -> i32 {
    unimplemented!()
}

pub(super) unsafe fn write_output(_src: *const u8, _num_bytes: usize) -> i32 {
    unimplemented!()
}

pub(super) unsafe fn write_debug(_src: *const u8, _num_bytes: usize) {
    unimplemented!()
}

pub(super) unsafe fn store_has(_path: *const u8, _path_len: usize) -> i32 {
    unimplemented!()
}

pub(super) unsafe fn store_read(
    _path: *const u8,
    _path_len: usize,
    _offset: usize,
    _dst: *mut u8,
    _max_bytes: usize,
) -> i32 {
    unimplemented!()
}

pub(super) unsafe fn store_write(
    _path: *const u8,
    _path_len: usize,
    _offset: usize,
    _src: *const u8,
    _num_bytes: usize,
) -> i32 {
    unimplemented!()
}

pub(super) unsafe fn store_delete(_path: *const u8, _len: usize) -> i32 {
    unimplemented!()
}

pub(super) unsafe fn store_delete_value(_path: *const u8, _len: usize) -> i32 {
    unimplemented!()
}

pub(super) unsafe fn store_list_size(_path: *const u8, _path_len: usize) -> i64 {
    unimplemented!()
}

pub(super) unsafe fn store_move(
    _from_path: *const u8,
    _from_path_len: usize,
    _to_path: *const u8,
    _to_path_len: usize,
) -> i32 {
    unimplemented!()
}

pub(super) unsafe fn store_copy(
    _from_path: *const u8,
    _from_path_len: usize,
    _to_path: *const u8,
    _to_path_len: usize,
) -> i32 {
    unimplemented!()
}

pub(super) unsafe fn reveal_preimage(
    _hash_addr: *const u8,
    _hash_len: usize,
    _destination_addr: *mut u8,
    _max_bytes: usize,
) -> i32 {
    unimplemented!()
}

pub(super) unsafe fn store_value_size(_path: *const u8, _path_len: usize) -> i32 {
    unimplemented!()
}

pub(super) unsafe fn reveal_metadata(
    _destination_addr: *mut u8,
    _max_bytes: usize,
) -> i32 {
    unimplemented!()
}

pub(super) unsafe fn reveal(
    _payload_addr: *const u8,
    _payload_len: usize,
    _destination_addr: *mut u8,
    _max_bytes: usize,
) -> i32 {
    unimplemented!()
}

#[cfg(feature = "experimental-storage-v2")]
pub(super) fn registry_size() -> usize {
    unimplemented!()
}

#[cfg(feature = "experimental-storage-v2")]
pub(super) fn registry_resize(_new_size: usize) {
    unimplemented!()
}

#[cfg(feature = "experimental-storage-v2")]
pub(super) unsafe fn database_contains(
    _db: usize,
    _key: *const u8,
    _key_len: usize,
) -> bool {
    unimplemented!()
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
    unimplemented!()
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
    unimplemented!()
}

#[cfg(feature = "experimental-storage-v2")]
pub(super) unsafe fn database_delete(
    _db: usize,
    _key: *const u8,
    _key_len: usize,
) -> i32 {
    unimplemented!()
}

#[cfg(feature = "experimental-storage-v2")]
pub(super) unsafe fn database_value_length(
    _db: usize,
    _key: *const u8,
    _key_len: usize,
) -> i64 {
    unimplemented!()
}

#[cfg(feature = "experimental-storage-v2")]
pub(super) fn database_clear(_db: usize) -> i32 {
    unimplemented!()
}

#[cfg(feature = "experimental-storage-v2")]
pub(super) fn database_move(_from_db: usize, _to_db: usize) -> i32 {
    unimplemented!()
}

#[cfg(feature = "experimental-storage-v2")]
pub(super) fn database_copy(_from_db: usize, _to_db: usize) -> i32 {
    unimplemented!()
}

#[cfg(feature = "experimental-storage-v2")]
pub(super) unsafe fn database_hash(_db: usize, _hash: *mut u8) -> i32 {
    unimplemented!()
}
