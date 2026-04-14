(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** Centralised storage-version predicates.

    This module mirrors the storage version logic found in
    [etherlink/kernel_latest/kernel/src/migration.rs].  The current version is
    held in a mutable reference, set once the value has been read from the
    kernel's durable storage via {!Evm_state.init_storage_version}.  All
    predicate functions consult the reference directly, removing the need for
    callers to thread a [~storage_version] parameter. *)

(** [set v] records [v] as the current storage version. *)
val set : int -> unit

(** {1 Feature predicates} *)

val simulation_v0 : unit -> bool

val simulation_v2 : unit -> bool

val struct_logger_activated : unit -> bool

val populate_delayed_inbox_disabled : unit -> bool

val call_tracer_activated : unit -> bool

val kernel_has_txs_in_storage : unit -> bool

val backlog_uses_gas : unit -> bool

val gas_limit_validation_enabled : unit -> bool

val gas_price_calypso : unit -> bool

val is_prague_enabled : unit -> bool

val gas_price_dionysus : unit -> bool

val blueprint_generation_enabled : unit -> bool

val block_storage_v2 : unit -> bool

val sub_block_latency_entrypoints : unit -> bool

val delayed_inbox_v2 : unit -> bool

val gas_price_ebisu : unit -> bool

val tezosx_blueprints_v1 : unit -> bool

val tezosx_tezos_blocks : unit -> bool

val sequencer_key_storage_migrated_to_world_state : unit -> bool

val ipc_paths_moved_to_base : unit -> bool

val tezosx_single_tx : unit -> bool
