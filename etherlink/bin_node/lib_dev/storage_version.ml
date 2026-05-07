(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(* This file reflects the storage version logic found at:
   * `etherlink/kernel_latest/kernel/src/migration.rs`
   It centralizes the EVM node's gates so it becomes easy to identify breaking
   changes. *)

let simulation_v0 ~storage_version = storage_version < 12

let simulation_v2 ~storage_version = storage_version > 12

let populate_delayed_inbox_disabled ~storage_version = storage_version < 15

let kernel_has_txs_in_storage ~storage_version = storage_version < 17

let gas_limit_validation_enabled ~storage_version = storage_version < 34

let is_prague_enabled ~storage_version = storage_version >= 37

let legacy_storage_compatible ~storage_version = storage_version < 41

let sub_block_latency_entrypoints_disabled ~storage_version =
  storage_version < 42

let tezosx_tezos_blocks ~storage_version = storage_version >= 49

let sequencer_key_storage_migrated_to_world_state ~storage_version =
  storage_version >= 50

let ipc_paths_moved_to_base ~storage_version = storage_version >= 51

let tezosx_single_tx ~storage_version = storage_version >= 52

let governance_config_moved_to_base ~storage_version = storage_version >= 53

let michelson_runtime_paths_moved_to_world_state ~storage_version =
  storage_version >= 57

let evm_config_moved_to_world_state ~storage_version = storage_version >= 58

let evm_accounts_isolated ~storage_version = storage_version >= 59

let simulation_trace_ipc_moved_to_base ~storage_version = storage_version >= 60

(** Highest kernel storage version this binary has been validated
    against. Mirror of [STORAGE_VERSION] in
    [etherlink/kernel_latest/kernel/src/storage.rs]. Bump whenever the
    latest kernel's [STORAGE_VERSION] is incremented and the new
    version's behaviour has been reviewed for node compatibility. *)
let max_supported_storage_version = 56

type error += Unsupported_kernel_storage_version of {found : int; max : int}

let () =
  register_error_kind
    `Permanent
    ~id:"evm_node.unsupported_kernel_storage_version"
    ~title:"Unsupported kernel storage version"
    ~description:
      "The kernel exposes a storage version that this binary has not been \
       validated against."
    ~pp:(fun ppf (found, max) ->
      Format.fprintf
        ppf
        "Kernel storage version %d is higher than the maximum supported by \
         this binary (%d). Upgrade the EVM node to a release that knows about \
         this kernel."
        found
        max)
    Data_encoding.(
      obj2 (req "found_storage_version" int31) (req "max_storage_version" int31))
    (function
      | Unsupported_kernel_storage_version {found; max} -> Some (found, max)
      | _ -> None)
    (fun (found, max) -> Unsupported_kernel_storage_version {found; max})

let check ~storage_version =
  let open Lwt_result_syntax in
  if Compare.Int.(storage_version <= max_supported_storage_version) then
    return_unit
  else
    tzfail
      (Unsupported_kernel_storage_version
         {found = storage_version; max = max_supported_storage_version})
