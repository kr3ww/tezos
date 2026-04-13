(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

type t = {
  chain_id : L2_types.chain_id;
  base_fee_per_gas : Z.t;
  minimal_nanotez_per_gas_unit : Q.t;
  minimal_nanotez_per_byte : Q.t;
}

val timeout : float

val fetch :
  chain_family:'f L2_types.chain_family ->
  ?cctxt:
    Evm_node_lib_dev_tezlink.Tezlink_imports.Imported_client
    .Protocol_client_context
    .full ->
  rpc_endpoint:Uri.t ->
  base_fee_factor:float ->
  unit ->
  t tzresult Lwt.t

val get_gas_limit :
  ?data:Ethereum_types.hash ->
  ?from:Ethereum_types.address ->
  ?to_:Ethereum_types.address ->
  ?value:Z.t ->
  rpc_endpoint:Uri.t ->
  base_fee_per_gas:Z.t ->
  unit ->
  Z.t tzresult Lwt.t
