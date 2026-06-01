(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Bounded retention for the teztale schema.

    A single entry point — [prune_below ~pool ~level] — deletes everything
    whose [level] column is strictly less than the given cutoff, plus any
    rows in child tables left orphaned by those deletions.

    Designed to be invoked periodically by long-running binaries that
    don't want unbounded storage growth. *)

(* ===== Level-keyed deletions ===== *)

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

(* ===== Orphan cleanup (run after the level-keyed deletions) ===== *)

let prune_blocks_reception =
  Caqti_request.Infix.(Caqti_type.(unit ->. unit))
    "DELETE FROM blocks_reception WHERE block NOT IN (SELECT id FROM blocks)"

let prune_operations_reception =
  Caqti_request.Infix.(Caqti_type.(unit ->. unit))
    "DELETE FROM operations_reception WHERE operation NOT IN (SELECT id FROM \
     operations)"

let prune_operations_inclusion =
  Caqti_request.Infix.(Caqti_type.(unit ->. unit))
    "DELETE FROM operations_inclusion WHERE block NOT IN (SELECT id FROM \
     blocks) OR operation NOT IN (SELECT id FROM operations)"

let prune_aggregated_operations =
  Caqti_request.Infix.(Caqti_type.(unit ->. unit))
    "DELETE FROM aggregated_operations WHERE operation NOT IN (SELECT id FROM \
     operations)"

let prune_dal_shard_assignments =
  Caqti_request.Infix.(Caqti_type.(unit ->. unit))
    "DELETE FROM dal_shard_assignments WHERE endorsing_right NOT IN (SELECT id \
     FROM endorsing_rights)"

(* Order: prune the parent (level-keyed) tables first so the orphan-cleanup
   [NOT IN (SELECT ...)] queries see a consistent state. *)
let prune_below pool ~level =
  let open Lwt_result_syntax in
  Caqti_lwt_unix.Pool.use
    (fun (module C : Caqti_lwt.CONNECTION) ->
      let* () = C.exec prune_blocks level in
      let* () = C.exec prune_operations level in
      let* () = C.exec prune_endorsing_rights level in
      let* () = C.exec prune_missing_blocks level in
      let* () = C.exec prune_cycles level in
      let* () = C.exec prune_blocks_reception () in
      let* () = C.exec prune_operations_reception () in
      let* () = C.exec prune_operations_inclusion () in
      let* () = C.exec prune_aggregated_operations () in
      C.exec prune_dal_shard_assignments ())
    pool
