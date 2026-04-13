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
  da_fee_per_byte_mutez : Z.t;
}

let timeout = 10.

let debug fmt = Debug.log ("network_info: " ^^ fmt)

let get_chain_id ~evm_node_endpoint =
  let open Lwt_result_syntax in
  debug "get_chain_id endpoint=%s" (Uri.to_string evm_node_endpoint) ;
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
  let (L2_types.Chain_id chain_id_z) = chain_id in
  debug "get_chain_id result=%a" Z.pp_print chain_id_z ;
  return chain_id

let get_base_fee_per_gas ~rpc_endpoint =
  let open Lwt_result_syntax in
  debug "get_base_fee_per_gas rpc_endpoint=%s" (Uri.to_string rpc_endpoint) ;
  let* fee_history =
    Batch.call
      (module Rpc_encodings.Eth_fee_history)
      ~evm_node_endpoint:rpc_endpoint
      ~keep_alive:true
      ~timeout
      (Qty Z.one, Latest, [])
  in
  let (Qty base_fee_per_gas) = Stdlib.List.hd fee_history.base_fee_per_gas in
  debug "get_base_fee_per_gas result=%a" Z.pp_print base_fee_per_gas ;
  return base_fee_per_gas

let get_gas_limit ?data ?from ?to_ ?(value = Z.one) ~rpc_endpoint
    ~base_fee_per_gas () =
  let open Lwt_result_syntax in
  let addr_opt_to_string = function
    | None -> "none"
    | Some addr -> Ethereum_types.Address.to_string addr
  in
  debug
    "get_gas_limit rpc_endpoint=%s from=%s to=%s value=%a base_fee=%a data=%s"
    (Uri.to_string rpc_endpoint)
    (addr_opt_to_string from)
    (addr_opt_to_string to_)
    Z.pp_print
    value
    Z.pp_print
    base_fee_per_gas
    (if Option.is_some data then "yes" else "no") ;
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
  debug "get_gas_limit result=%a" Z.pp_print gas_limit ;
  return gas_limit

let get_da_fee_per_byte_mutez cctxt =
  let open Lwt_result_syntax in
  let* filter_json =
    Tezos_shell_services.Block_services.Empty.Mempool.get_filter cctxt ()
  in
  let*? nanotez =
    match filter_json with
    | `O fields -> (
        match Stdlib.List.assoc_opt "minimal_nanotez_per_byte" fields with
        | Some (`A (`String n :: _)) -> (
            try Ok (Z.of_string n)
            with _ ->
              Error
                [
                  error_of_fmt
                    "DA fee: minimal_nanotez_per_byte value %S is not a valid \
                     integer"
                    n;
                ])
        | _ ->
            Error
              [
                error_of_fmt
                  "DA fee: minimal_nanotez_per_byte field missing or malformed \
                   in mempool filter JSON";
              ])
    | _ ->
        Error
          [
            error_of_fmt
              "DA fee: unexpected mempool filter JSON shape (expected object)";
          ]
  in
  debug "get_da_fee_per_byte_mutez nanotez_per_byte=%a" Z.pp_print nanotez ;
  return Z.(nanotez / of_int 1000)

let fetch (type f) ~(chain_family : f L2_types.chain_family) ?cctxt
    ~rpc_endpoint ~base_fee_factor () =
  let open Lwt_result_syntax in
  debug
    "fetch chain_family=%s rpc_endpoint=%s base_fee_factor=%.3f"
    (match chain_family with
    | L2_types.EVM -> "evm"
    | L2_types.Michelson -> "michelson")
    (Uri.to_string rpc_endpoint)
    base_fee_factor ;
  match chain_family with
  | L2_types.EVM ->
      let* chain_id = get_chain_id ~evm_node_endpoint:rpc_endpoint in
      let* base_fee_per_gas = get_base_fee_per_gas ~rpc_endpoint in
      let base_fee_per_gas =
        Z.(to_float base_fee_per_gas *. base_fee_factor |> of_float)
      in
      debug
        "fetch result chain_id=%a base_fee_per_gas=%a"
        Z.pp_print
        (let (L2_types.Chain_id chain_id_z) = chain_id in
         chain_id_z)
        Z.pp_print
        base_fee_per_gas ;
      return {chain_id; base_fee_per_gas; da_fee_per_byte_mutez = Z.zero}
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
      let* da_fee_per_byte_mutez = get_da_fee_per_byte_mutez cctxt in
      debug
        "fetch result chain_id=%a base_fee_per_gas=%a da_fee_per_byte_mutez=%a"
        Z.pp_print
        (let (L2_types.Chain_id chain_id_z) = chain_id in
         chain_id_z)
        Z.pp_print
        base_fee_per_gas
        Z.pp_print
        da_fee_per_byte_mutez ;
      return {chain_id; base_fee_per_gas; da_fee_per_byte_mutez}
