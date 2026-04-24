(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(** [start ~store ~config ()] starts the compression worker.

    @param db_load ratio 0.0-1.0 of time to hold the DB lock
      (default 1.0) *)
val start :
  store:Evm_store.t ->
  config:Configuration.sqlite_compression_config ->
  ?db_load:float ->
  unit ->
  unit tzresult Lwt.t

(** [incremental_maintenance ~next_blueprint_number] notifies the worker
    that a blueprint has been applied. The worker only runs maintenance
    when [next_blueprint_number] is a multiple of the configured
    [maintenance_interval]. No-op if the worker has not been started. *)
val incremental_maintenance : next_blueprint_number:Z.t -> unit
