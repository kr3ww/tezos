(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

type preconfirmed_data = {
  timestamp : Ptime.t;
  block_number : Ethereum_types.quantity;
}

type ic_bench = {
  sent : (Ethereum_types.hash, Ptime.t) Stdlib.Hashtbl.t;
  included : (Ethereum_types.hash, Ptime.t) Stdlib.Hashtbl.t;
  preconfirmed : (Ethereum_types.hash, preconfirmed_data) Stdlib.Hashtbl.t;
}

type ic_data = {ic_bench : ic_bench; oc : out_channel}

type attempt = Always | Never | Number of int

val make_tezos_cctxt :
  Uri.t ->
  Evm_node_lib_dev_tezlink.Tezlink_imports.Imported_client
  .Protocol_client_context
  .wrap_full

val run :
  chain_family:'f L2_types.chain_family ->
  scenario:[< `ERC20 | `XTZ] ->
  relay_endpoint:Uri.t ->
  rpc_endpoint:Uri.t ->
  ws_endpoint:Uri.t option ->
  controller:'f Account.signer ->
  max_active_eoa:int ->
  max_transaction_batch_length:int option ->
  max_lifespan_s:int ->
  spawn_interval:float ->
  tick_interval:float ->
  base_fee_factor:float ->
  initial_balance:Z.t ->
  txs_per_salvo:int ->
  elapsed_time_between_report:float ->
  dummy_data_size:int option ->
  retry_attempt:attempt ->
  benchmark_instant_confirmations:string option ->
  fresh_dst_probability:float ->
  unit tzresult Lwt.t

val deploy :
  cctxt:
    Evm_node_lib_dev_tezlink.Tezlink_imports.Imported_client
    .Protocol_client_context
    .full ->
  chain_family:L2_types.evm_chain_family L2_types.chain_family ->
  ?nonce:Z.t ->
  ?gas_limit:Z.t ->
  rpc_endpoint:Uri.t ->
  scenario:[< `Custom of string | `ERC20] ->
  Network_info.t ->
  L2_types.evm_chain_family Account.t ->
  string tzresult Lwt.t

val start_new_head_monitor : ws_uri:Uri.t -> unit tzresult Lwt.t

val start_blueprint_follower :
  chain_family:'f L2_types.chain_family ->
  cctxt:
    Evm_node_lib_dev_tezlink.Tezlink_imports.Imported_client
    .Protocol_client_context
    .wrap_full ->
  relay_endpoint:Uri.t ->
  rpc_endpoint:Uri.t ->
  max_lifespan_s:int ->
  ?ic_data:ic_data ->
  unit ->
  'a tzresult Lwt.t

val get_transaction_receipt :
  Uri.t -> Ethereum_types.hash -> Transaction_receipt.t tzresult Lwt.t
