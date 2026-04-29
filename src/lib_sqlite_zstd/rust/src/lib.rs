// SPDX-License-Identifier: MIT
// SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>

use libc::c_int;

const SQLITE_OK: c_int = 0;
const SQLITE_ERROR: c_int = 1;

/// C entry point called from OCaml via C stub.
/// Registers all sqlite-zstd SQL functions on the given db handle.
///
/// # Safety
///
/// `db` must be a valid, non-null pointer to an open sqlite3 database.
#[no_mangle]
pub unsafe extern "C" fn octez_sqlite_zstd_init(db: *mut rusqlite::ffi::sqlite3) -> c_int {
    if db.is_null() {
        return SQLITE_ERROR;
    }
    // from_handle creates a non-owning Connection (won't close on drop)
    let conn = match unsafe { rusqlite::Connection::from_handle(db) } {
        Ok(c) => c,
        Err(_) => return SQLITE_ERROR,
    };
    match sqlite_zstd::load(&conn) {
        Ok(()) => SQLITE_OK,
        Err(_) => SQLITE_ERROR,
    }
}
