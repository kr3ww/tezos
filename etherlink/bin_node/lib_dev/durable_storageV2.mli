(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(** Typed access layer for the EVM node durable storage.

    All durable storage access MUST go through this module.
    Raw path manipulation via [Durable_storage_path] is
    temporarily exposed for backward compatibility but new code
    MUST use the typed [path] GADT instead. *)

open Ethereum_types

type state = Pvm.State.t

(** {2 Account info} *)

module AccountInfo : sig
  type t = {balance : quantity; nonce : quantity; code_hash : hash}

  val encode : t -> bytes

  val decode_opt : bytes -> t option

  val decode_exn : bytes -> t
end

(** {2 Typed path GADT} *)

type _ path =
  | Evm_node_flag : unit path
  | Sequencer_key : Signature.Public_key.t path
  | Sequencer_upgrade : Evm_events.Sequencer_upgrade.t path
  | Delayed_input : bytes path
  | Single_tx_input : bytes path
  | Assemble_block_input : bytes path
  | Chain_id : L2_types.chain_id path
  | Michelson_runtime_chain_id : L2_types.chain_id path
  | Kernel_version : string path
  | Kernel_root_hash : string path
  | Minimum_base_fee_per_gas : Z.t path
  | Da_fee_per_byte : quantity path
  | Maximum_gas_per_transaction : quantity path
  | Backlog : Z.t path
  | Kernel_upgrade : Evm_events.Upgrade.t path
  | Sequencer_pool_address : address path
  | Multichain_flag : bool path
  | Account_info : address -> AccountInfo.t path
  | Account_balance : address -> quantity path
  | Account_nonce : address -> quantity path
  | Account_code : address -> hex path
  | Account_storage : address * string -> hex path
  | Code_value : hash -> hex path
  | Trace_input : bytes path
  | Maximum_allowed_ticks : int64 path
  | Kernel_boot_wasm : bytes path
  | Kernel_verbosity : Events.kernel_log_level path
  | Tezosx_simulation_input : bytes path
  | Raw_path : string -> bytes path
  | Current_block_number : _ L2_types.chain_family -> quantity path
  | Delayed_inbox : unit path
  | Evm_events_dir : unit path
  | Delayed_transaction : hash -> bytes path
  | Delayed_transaction_hashes : unit path
  | Reboot_counter : bytes path
  | Current_block_hash : _ L2_types.chain_family -> bytes path
  | Current_block : _ L2_types.chain_family -> bytes path
  | Block_by_hash : _ L2_types.chain_family * block_hash -> bytes path
  | Current_receipts : _ L2_types.chain_family -> bytes path
  | Current_transactions_objects : _ L2_types.chain_family -> bytes path
  | Transaction_receipt : hash -> bytes path
  | Transaction_object : hash -> bytes path
  | Block_by_number : _ L2_types.chain_family * Z.t -> bytes path
  | Michelson_to_evm_gas_multiplier : int64 path
  | Account_code_hash : address -> hash path
  | Blueprint_chunk : Z.t * int -> bytes path
  | Blueprint_nb_chunks : Z.t -> bytes path
  | Blueprint_current_generation : bytes path
  | Blueprint_generation : Z.t -> bytes path
  | Evm_events_length : bytes path
  | Evm_events_nth : int -> bytes path
  | Trace_root_indexed : string option -> unit path
  | Trace_logs_length : string option -> bytes path
  | Trace_opcode : string option * int -> bytes path
  | Trace_output_gas : string option -> bytes path
  | Trace_output_failed : string option -> bytes path
  | Trace_output_return_value : string option -> bytes path
  | Trace_call_trace : string option * int -> bytes path
  | Trace_call_trace_length : string option -> bytes path
  | Chain_family_config : L2_types.chain_id -> bytes path
  | Block_header_current : bytes path
  | Transaction_receipts_dir : unit path
  | Transaction_objects_dir : unit path
  | Safe_current_receipts : bytes path
  | Tezosx_entrypoints_input : bytes path
  | Tezosx_entrypoints_result : bytes path
  | Tezos_account_info : Signature.V2.Public_key_hash.t -> bytes path
  | Tezos_ethereum_alias : Signature.V2.Public_key_hash.t -> bytes path

(** {2 Typed operations} *)

val storage_version : state -> int tzresult Lwt.t

val read : 'a path -> state -> 'a tzresult Lwt.t

val read_opt : 'a path -> state -> 'a option tzresult Lwt.t

val write : 'a path -> 'a -> state -> state tzresult Lwt.t

val delete : 'a path -> state -> state tzresult Lwt.t

val delete_dir : 'a path -> state -> state tzresult Lwt.t

val exists : 'a path -> state -> bool tzresult Lwt.t

val subkeys : 'a path -> state -> string trace tzresult Lwt.t
