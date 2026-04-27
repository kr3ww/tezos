(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(** One-shot startup migration that zstd-compresses the legacy uncompressed
    rows of the four target BLOB columns, then reclaims disk space via
    [VACUUM INTO] followed by a file rename. Interruptible: progress is
    persisted in a lazily-created [sqlite_compression_migration] table
    (one row per target table), so a crash or restart resumes where the
    previous run left off.

    The four target columns are
    {!type:Configuration.sqlite_compression_config}'s hardcoded targets:

    - [blueprints.payload]
    - [blocks.block]
    - [transactions.receipt_fields]
    - [transactions.object_fields]

    The migration does nothing ({!Sqlite.t} returned unchanged) when:
    - the cursor table does not exist, AND
    - no target column has any row starting with a non-zstd byte pattern.

    On success, the cursor table is dropped; the next startup therefore
    skips the migration immediately.

    On [VACUUM INTO] failure, the cursor table is preserved (so the next
    startup re-attempts the vacuum) and the temporary output file is
    cleaned up. The error is propagated to the caller. *)

(** [run_if_needed ~store ~path ~open_store cfg] runs the compression
    migration and returns the (possibly reopened) store. [~open_store]
    is used to reopen after [VACUUM INTO] + rename. Must be called after
    the store has been opened and before any client work runs against
    it. *)
val run_if_needed :
  store:Sqlite.t ->
  path:string ->
  open_store:(unit -> Sqlite.t tzresult Lwt.t) ->
  Configuration.sqlite_compression_config ->
  Sqlite.t tzresult Lwt.t
