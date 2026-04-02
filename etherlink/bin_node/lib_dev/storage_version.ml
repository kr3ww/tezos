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

let version = ref 0

let set v = version := v

let simulation_v0 () = !version < 12

let simulation_v2 () = !version > 12

let struct_logger_activated () = !version >= 14

let populate_delayed_inbox_disabled () = !version < 15

let call_tracer_activated () = !version >= 16

let kernel_has_txs_in_storage () = !version < 17

let backlog_uses_gas () = !version >= 32

let gas_limit_validation_enabled () = !version < 34

(* Etherlink 3 — Calypso: kernel storage versions 32–34 *)
let gas_price_calypso () = !version >= 32 && !version < 35

let is_prague_enabled () = !version >= 37

(* Etherlink 4 — Dionysus: kernel storage versions 35–37 *)
let gas_price_dionysus () = !version >= 35 && !version < 38

let blueprint_generation_enabled () = !version >= 39

(* Etherlink 5 — Ebisu: kernel storage versions 38–43 *)
let gas_price_ebisu () = !version >= 38 && !version < 44

let block_storage_v2 () = !version >= 41

let sub_block_latency_entrypoints () = !version >= 42

let delayed_inbox_v2 () = !version >= 43

let tezosx_blueprints_v1 () = !version >= 48

let tezosx_tezos_blocks () = !version >= 49

let sequencer_key_storage_migrated_to_world_state () = !version >= 50

let ipc_paths_moved_to_base () = !version >= 51

let tezosx_single_tx ~storage_version = storage_version >= 52
