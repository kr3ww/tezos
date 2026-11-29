(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Bounded retention for the teztale schema.

    A single entry point — [prune_below ~pool ~level] — deletes everything
    whose [level] column is strictly less than the given cutoff, together
    with the rows in child tables that reference them.

    Designed to be invoked periodically by long-running binaries that
    don't want unbounded storage growth.

    {2 Deletion order}

    Foreign keys point from child tables to the level-keyed parent tables:
    - [blocks_reception.block]            -> [blocks]
    - [operations_inclusion.block]        -> [blocks]
    - [operations_inclusion.operation]    -> [operations]
    - [operations_reception.operation]    -> [operations]
    - [aggregated_operations.operation]   -> [operations]
    - [dal_shard_assignments.endorsing_right] -> [endorsing_rights]

    With foreign-key enforcement on (always the case on PostgreSQL; on
    SQLite when [PRAGMA foreign_keys=ON]), a parent row cannot be deleted
    while a child still references it.  We therefore delete the children
    {e first}, selecting them by their parent's level, and only then the
    parents.  [missing_blocks] and [cycles] have no inbound references and
    can be deleted in any order. *)

(* ===== Child tables (deleted first, selected by parent level) ===== *)

let prune_blocks_reception =
  Caqti_request.Infix.(Caqti_type.(int32 ->. unit))
    "DELETE FROM blocks_reception WHERE block IN (SELECT id FROM blocks WHERE \
     level < ?)"

let prune_operations_reception =
  Caqti_request.Infix.(Caqti_type.(int32 ->. unit))
    "DELETE FROM operations_reception WHERE operation IN (SELECT id FROM \
     operations WHERE level < ?)"

let prune_operations_inclusion =
  Caqti_request.Infix.(Caqti_type.(t2 int32 int32 ->. unit))
    "DELETE FROM operations_inclusion WHERE block IN (SELECT id FROM blocks \
     WHERE level < ?) OR operation IN (SELECT id FROM operations WHERE level < \
     ?)"

let prune_aggregated_operations =
  Caqti_request.Infix.(Caqti_type.(int32 ->. unit))
    "DELETE FROM aggregated_operations WHERE operation IN (SELECT id FROM \
     operations WHERE level < ?)"

let prune_dal_shard_assignments =
  Caqti_request.Infix.(Caqti_type.(int32 ->. unit))
    "DELETE FROM dal_shard_assignments WHERE endorsing_right IN (SELECT id \
     FROM endorsing_rights WHERE level < ?)"

(* ===== Parent / standalone tables (deleted after their children) ===== *)

let prune_blocks =
  Caqti_request.Infix.(Caqti_type.(int32 ->. unit))
    "DELETE FROM blocks WHERE level < ?"

let prune_operations =
  Caqti_request.Infix.(Caqti_type.(int32 ->. unit))
    "DELETE FROM operations WHERE level < ?"

let prune_endorsing_rights =
  Caqti_request.Infix.(Caqti_type.(int32 ->. unit))
    "DELETE FROM endorsing_rights WHERE level < ?"

let prune_missing_blocks =
  Caqti_request.Infix.(Caqti_type.(int32 ->. unit))
    "DELETE FROM missing_blocks WHERE level < ?"

(* A cycle's row tracks where it starts and how many blocks it spans.
   Drop a cycle row only once its last level is strictly below the cutoff. *)
let prune_cycles =
  Caqti_request.Infix.(Caqti_type.(int32 ->. unit))
    "DELETE FROM cycles WHERE level + size < ?"

(* Children first (so no foreign key is left dangling at the moment a parent
   is deleted), then the level-keyed parent and standalone tables. *)
let prune_below pool ~level =
  let open Lwt_result_syntax in
  Caqti_lwt_unix.Pool.use
    (fun (module C : Caqti_lwt.CONNECTION) ->
      let* () = C.exec prune_blocks_reception level in
      let* () = C.exec prune_operations_reception level in
      let* () = C.exec prune_operations_inclusion (level, level) in
      let* () = C.exec prune_aggregated_operations level in
      let* () = C.exec prune_dal_shard_assignments level in
      let* () = C.exec prune_blocks level in
      let* () = C.exec prune_operations level in
      let* () = C.exec prune_endorsing_rights level in
      let* () = C.exec prune_missing_blocks level in
      C.exec prune_cycles level)
    pool
