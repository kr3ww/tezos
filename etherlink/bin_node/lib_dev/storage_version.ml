(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(* This file reflects the storage version logic found at:
   `etherlink/kernel_latest/kernel/src/migration.rs`
   It centralizes the EVM node's gates so it becomes easy to identify breaking
   changes.

   The current storage version is held in a mutable reference and set once the
   value has been read from the kernel's durable storage.  All predicate
   functions consult the reference directly, removing the need for callers to
   thread a [~storage_version] parameter.

   See {!Evm_state.init_storage_version} for the initialization point. *)

let version = ref None

let set v = version := Some v

let get () =
  match !version with
  | Some v -> v
  | None ->
      invalid_arg
        "Storage_version: not initialized (init_storage_version was not called)"

let simulation_v0 () = get () < 12

let simulation_v2 () = get () > 12

let struct_logger_activated () = get () >= 14

let populate_delayed_inbox_disabled () = get () < 15

let call_tracer_activated () = get () >= 16

let kernel_has_txs_in_storage () = get () < 17

let backlog_uses_gas () = get () >= 32

let gas_limit_validation_enabled () = get () < 34

(* Etherlink 3 — Calypso: kernel storage versions 32–34 *)
let gas_price_calypso () =
  let v = get () in
  v >= 32 && v < 35

let is_prague_enabled () = get () >= 37

(* Etherlink 4 — Dionysus: kernel storage versions 35–37 *)
let gas_price_dionysus () =
  let v = get () in
  v >= 35 && v < 38

let blueprint_generation_enabled () = get () >= 39

(* Etherlink 5 — Ebisu: kernel storage versions 38–43 *)
let gas_price_ebisu () =
  let v = get () in
  v >= 38 && v < 44

let block_storage_v2 () = get () >= 41

let sub_block_latency_entrypoints () = get () >= 42

let delayed_inbox_v2 () = get () >= 43

let tezosx_blueprints_v1 () = get () >= 48

let tezosx_tezos_blocks () = get () >= 49

let sequencer_key_storage_migrated_to_world_state () = get () >= 50

let ipc_paths_moved_to_base () = get () >= 51

let tezosx_single_tx () = get () >= 52
