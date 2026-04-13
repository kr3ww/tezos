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

let timeout = 10.

let get_chain_id ~evm_node_endpoint =
  let open Lwt_result_syntax in
  let* chain_id =
    Batch.call
      (module Rpc_encodings.Chain_id)
      ~keep_alive:true
      ~timeout
      ~evm_node_endpoint
      ()
  in
  let mainnet_chain_id = Configuration.chain_id Mainnet in
  let* () =
    when_ (chain_id = mainnet_chain_id) @@ fun () ->
    Lwt_result.ok (Floodgate_events.mainnet_experiment ())
  in
  return chain_id

let get_base_fee_per_gas ~rpc_endpoint =
  let open Lwt_result_syntax in
  let* fee_history =
    Batch.call
      (module Rpc_encodings.Eth_fee_history)
      ~evm_node_endpoint:rpc_endpoint
      ~keep_alive:true
      ~timeout
      (Qty Z.one, Latest, [])
  in
  let (Qty base_fee_per_gas) = Stdlib.List.hd fee_history.base_fee_per_gas in
  return base_fee_per_gas

let get_gas_limit ?data ?from ?to_ ?(value = Z.one) ~rpc_endpoint
    ~base_fee_per_gas () =
  let open Lwt_result_syntax in
  let* (Qty gas_limit) =
    Batch.call
      (module Rpc_encodings.Get_estimate_gas)
      ~evm_node_endpoint:rpc_endpoint
      ~keep_alive:true
      ~timeout
      ( {
          from;
          to_;
          gas = None;
          gasPrice = Some (Qty base_fee_per_gas);
          value = Some (Qty value);
          data;
          access_list = [];
          authorization_list = [];
        },
        Block_parameter Latest,
        Ethereum_types.AddressMap.empty )
  in
  return gas_limit

let get_minimal_nanotez cctxt =
  let open Lwt_result_syntax in
  let open Evm_node_lib_dev_tezlink.Tezlink_imports in
  let* filter_json =
    Tezos_shell_services.Block_services.Empty.Mempool.get_filter cctxt ()
  in
  let*? config =
    try
      Ok
        (Data_encoding.Json.destruct
           Imported_protocol_plugin.Mempool.config_encoding
           filter_json)
    with exn ->
      Error
        [
          error_of_fmt
            "Minimal fees: cannot decode mempool filter: %s"
            (Printexc.to_string exn);
        ]
  in
  (* Kept as exact rationals: both prices can be fractional in nanotez,
     and the caller converts to mutez once over the whole operation with a
     ceiling. Rounding here would underpay the prevalidator's minimum. *)
  return
    ( Imported_protocol_plugin.Mempool.get_minimal_nanotez_per_gas_unit config,
      Imported_protocol_plugin.Mempool.get_minimal_nanotez_per_byte config )

let fetch (type f) ~(chain_family : f L2_types.chain_family) ?cctxt
    ~rpc_endpoint ~base_fee_factor () =
  let open Lwt_result_syntax in
  match chain_family with
  | L2_types.EVM ->
      let* chain_id = get_chain_id ~evm_node_endpoint:rpc_endpoint in
      let* base_fee_per_gas = get_base_fee_per_gas ~rpc_endpoint in
      let base_fee_per_gas =
        Z.(to_float base_fee_per_gas *. base_fee_factor |> of_float)
      in
      return
        {
          chain_id;
          base_fee_per_gas;
          minimal_nanotez_per_gas_unit = Q.zero;
          minimal_nanotez_per_byte = Q.zero;
        }
  | L2_types.Michelson ->
      let*? cctxt =
        Option.to_result
          ~none:
            [
              error_of_fmt
                "Network_info.fetch: ~cctxt is required for the Michelson \
                 chain family";
            ]
          cctxt
      in
      let* chain_id = Tezos_shell_services.Chain_services.chain_id cctxt () in
      let chain_id =
        Evm_node_lib_dev_tezlink.Tezos_types.l2_chain_id_from_protocol_chain_id
          chain_id
      in
      let base_fee_per_gas = Z.zero in
      let* minimal_nanotez_per_gas_unit, minimal_nanotez_per_byte =
        get_minimal_nanotez cctxt
      in
      return
        {
          chain_id;
          base_fee_per_gas;
          minimal_nanotez_per_gas_unit;
          minimal_nanotez_per_byte;
        }
