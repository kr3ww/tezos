(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Bounded retention for the teztale schema. *)

(** [prune_below ~pool ~level] deletes every row whose [level] is strictly
    less than [level] from the level-keyed tables ([blocks], [operations],
    [endorsing_rights], [missing_blocks], [cycles]) and then garbage-
    collects rows in child tables ([blocks_reception], [operations_reception],
    [operations_inclusion], [aggregated_operations],
    [dal_shard_assignments]) left orphaned by those deletions.

    Safe to call at any time; pruning is idempotent and only removes rows
    that no longer satisfy the FK pointing back to a retained parent. *)
val prune_below :
  ( Caqti_lwt.connection,
    ([> Caqti_error.call_or_retrieve] as 'e) )
  Caqti_lwt_unix.Pool.t ->
  level:int32 ->
  (unit, 'e) Lwt_result.t
