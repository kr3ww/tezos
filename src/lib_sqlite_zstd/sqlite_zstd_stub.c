/*************************************************************************/
/*                                                                       */
/* SPDX-License-Identifier: MIT                                          */
/* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>          */
/*                                                                       */
/*************************************************************************/

#include <caml/mlvalues.h>
#include <caml/fail.h>
#include <sqlite3.h>
#include "sqlite3_ocaml_stubs.h"

/* Provided by the Rust static archive (liboctez_sqlite_zstd.a) */
int octez_sqlite_zstd_init(sqlite3 *db);

CAMLprim value caml_sqlite3_register_zstd(value v_db)
{
    sqlite3 *db = ocaml_sqlite3_db(v_db);

    if (db == NULL)
        caml_failwith("sqlite_zstd: invalid sqlite3 handle");

    if (octez_sqlite_zstd_init(db) != 0)
        caml_failwith("sqlite_zstd: init failed");

    return Val_unit;
}
