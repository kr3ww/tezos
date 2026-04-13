(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

open Evm_node_lib_dev_tezlink.Tezlink_imports
open Evm_node_lib_dev_tezlink.Tezos_types

type invocation_parameters = {
  destination : Contract.t;
  arg : Alpha_context.Script.expr;
  fee : Tez.t;
  gas_limit : Alpha_context.Gas.Arith.integral;
  entrypoint : Imported_protocol.Entrypoint_repr.t;
}

type destination =
  | Implicit of Signature.V2.Public_key_hash.t
  | Originated of invocation_parameters

type transfer = {
  src : L2_types.michelson_chain_family Account.t;
  dst : destination;
  amount : Tez.t;
  fee : Tez.t;
  gas_limit : Alpha_context.Gas.Arith.integral;
  storage_limit : Z.t;
  fresh_dst : bool;
}

let debug fmt = Debug.log ("craft: " ^^ fmt)

let eth_prepare_and_forge_tx ?to_ ?data ~gas_limit ~base_fee_per_gas ~chain_id
    ~nonce ~value ~signer () =
  let open Efunc_core in
  let open Lwt_result_syntax in
  debug
    "eth_prepare_and_forge_tx to=%s data=%s gas_limit=%a base_fee=%a \
     chain_id=%d nonce=%d value=%a"
    (match to_ with None -> "none" | Some _ -> "some")
    (if Option.is_some data then "yes" else "no")
    Z.pp_print
    gas_limit
    Z.pp_print
    base_fee_per_gas
    chain_id
    nonce
    Z.pp_print
    value ;
  let unsigned =
    Eth.
      {
        ti_max_priority_fee = Z.succ base_fee_per_gas;
        ti_max_fee = base_fee_per_gas;
        ti_value = value;
        ti_data = data;
        ti_chain_id = chain_id;
        ti_nonce = nonce;
        ti_gas_limit = Z.to_int gas_limit;
        ti_access_list = [];
        ti_signature = None;
        ti_to = to_;
        ti_max_fee_per_blob_gas = None;
        ti_blob_versioned_hashes = [];
        ti_blobs = [];
      }
  in
  let+ ti_signature =
    Eth_signer.sign signer (Rope.to_string (Forge.transaction unsigned))
  in
  Evm.of_rope
  @@ Forge.transaction {unsigned with ti_signature = Some ti_signature}

let eth_transfer ?nonce ?to_ ?data ~value ~gas_limit ~infos
    ~(from : L2_types.evm_chain_family Account.t) () =
  let open Lwt_result_syntax in
  debug
    "eth_transfer from=%a to=%s gas_limit=%a value=%a data=%s nonce=%s"
    Account.pp_pkh
    from
    (match to_ with None -> "none" | Some _ -> "some")
    Z.pp_print
    gas_limit
    Z.pp_print
    value
    (if Option.is_some data then "yes" else "no")
    (match nonce with None -> "auto" | Some n -> Z.to_string n) ;
  let nonce = Option.value nonce ~default:from.Account.nonce |> Z.to_int in
  let (L2_types.Chain_id chain_id) = infos.Network_info.chain_id in
  let (Eth_signer signer) = from.signer in
  let+ txn =
    eth_prepare_and_forge_tx
      ?to_
      ?data
      ~value
      ~gas_limit
      ~base_fee_per_gas:infos.base_fee_per_gas
      ~chain_id:(Z.to_int chain_id)
      ~nonce
      ~signer
      ()
  in
  Ethereum_types.Hex (txn :> string)

let eth_transfer_exn ?nonce ?to_ ?data ~value ~gas_limit ~infos ~from () =
  let open Lwt_syntax in
  let* res = eth_transfer ?nonce ?to_ ?data ~value ~gas_limit ~infos ~from () in
  match res with
  | Ok res -> return res
  | Error err ->
      debug "eth_transfer_exn failed: %a" pp_print_trace err ;
      Stdlib.failwith
        (Format.asprintf "Could not craft the transfer: %a" pp_print_trace err)

let eth_transfer_with_obj_exn ?nonce ?to_ ?data ~value ~gas_limit ~infos ~from
    () =
  let open Lwt_result_syntax in
  let*! raw_tx =
    eth_transfer_exn ?nonce ~infos ~from ?to_ ~gas_limit ~value ?data ()
  in
  let (Ethereum_types.Hex raw_tx_hex) = raw_tx in
  debug "eth_transfer_with_obj_exn raw_tx_len=%d" (String.length raw_tx_hex) ;
  let*? transaction_object =
    Transaction_object.decode @@ Ethereum_types.hex_to_bytes raw_tx
  in
  return (raw_tx, transaction_object)

let manager_op_of_transfer
    {src; dst; amount; fee; gas_limit; storage_limit; fresh_dst} counter =
  let (Mich_address pkh) = src.address in
  let account_creation_storage = Z.of_int 300 in
  let storage_limit =
    if fresh_dst then Z.add account_creation_storage storage_limit
    else storage_limit
  in
  let operation =
    let parameters =
      let open Tezos_micheline in
      Alpha_context.Script.lazy_expr
        (match dst with
        | Implicit _ ->
            Micheline.strip_locations
              (Prim (0, Imported_protocol.Michelson_v1_primitives.D_Unit, [], []))
        | Originated x -> x.arg)
    in
    let entrypoint =
      match dst with
      | Implicit _ -> Alpha_context.Entrypoint.default
      | Originated x -> x.entrypoint
    in
    let destination =
      match dst with
      | Implicit x -> Contract.of_implicit x
      | Originated x -> x.destination
    in
    Alpha_context.Transaction {amount; parameters; entrypoint; destination}
  in
  Alpha_context.Manager_operation
    {source = pkh; fee; counter; operation; gas_limit; storage_limit}

let sign_and_encode_operation branch sk
    (Alpha_context.Contents_list contents_list as packed_contents_list) =
  let open Lwt_result_syntax in
  let bytes =
    Data_encoding.Binary.to_bytes_exn
      Alpha_context.Operation.unsigned_encoding
      ({branch}, packed_contents_list)
  in
  let signature =
    Some (Signature.V2.sign ~watermark:Signature.Generic_operation sk bytes)
  in
  let protocol_data : Alpha_context.packed_protocol_data =
    Alpha_context.Operation_data {contents = contents_list; signature}
  in
  let packed_op : Alpha_context.packed_operation =
    {shell = {branch}; protocol_data}
  in
  let encoded_op =
    Data_encoding.Binary.to_bytes_exn Alpha_context.Operation.encoding packed_op
  in
  let* op =
    Evm_node_lib_dev.Tezlink_prevalidation.Parsing.parse_for_queue encoded_op
  in
  let hex = Ethereum_types.hex_of_bytes encoded_op in
  return (hex, op)

let cost_of_manager_operation =
  Alpha_context.Gas.Arith.integral_of_int_exn 2_200

let bls_proof (sk : Signature.V2.secret_key) =
  match sk with
  | Bls sk -> Signature.Bls.of_bytes_opt (Signature.Bls.pop_prove sk)
  | _ -> None

let micheline_transfer_with_obj_exn ~nonce ?reveal_nonce branch transfer =
  debug
    "micheline_transfer_with_obj_exn src=%a amount_mutez=%a fee_mutez=%a \
     fresh_dst=%b nonce=%a"
    Account.pp_pkh
    transfer.src
    Z.pp_print
    (Tez.to_mutez_z transfer.amount)
    Z.pp_print
    (Tez.to_mutez_z transfer.fee)
    transfer.fresh_dst
    Z.pp_print
    nonce ;
  let (Mich_signer sk) = transfer.src.signer in
  let (Mich_address pkh) = transfer.src.address in
  let pk = Signature.V2.Secret_key.to_public_key sk in
  let packed_contents_list =
    match reveal_nonce with
    | Some reveal_nonce ->
        let proof = bls_proof sk in
        let reveal =
          Alpha_context.Manager_operation
            {
              source = pkh;
              fee = Tez.zero;
              counter =
                Alpha_context.Manager_counter.Internal_for_tests.of_int
                @@ Z.to_int reveal_nonce;
              gas_limit = cost_of_manager_operation;
              storage_limit = Z.zero;
              operation = Reveal {public_key = pk; proof};
            }
        in
        let counter =
          Alpha_context.Manager_counter.Internal_for_tests.of_int
          @@ Z.to_int nonce
        in
        let manager_op = manager_op_of_transfer transfer counter in
        Alpha_context.Contents_list
          (Alpha_context.Cons (reveal, Single manager_op))
    | None ->
        let counter =
          Alpha_context.Manager_counter.Internal_for_tests.of_int
          @@ Z.to_int nonce
        in
        let manager_op = manager_op_of_transfer transfer counter in
        Alpha_context.Contents_list (Alpha_context.Single manager_op)
  in
  sign_and_encode_operation branch sk packed_contents_list

let micheline_standalone_reveal_exn ~nonce branch ~fee
    (src : L2_types.michelson_chain_family Account.t) =
  debug
    "micheline_standalone_reveal_exn src=%a nonce=%a"
    Account.pp_pkh
    src
    Z.pp_print
    nonce ;
  let (Mich_signer sk) = src.signer in
  let (Mich_address pkh) = src.address in
  let pk = Signature.V2.Secret_key.to_public_key sk in
  let proof = bls_proof sk in
  let counter =
    Alpha_context.Manager_counter.Internal_for_tests.of_int @@ Z.to_int nonce
  in
  let reveal =
    Alpha_context.Manager_operation
      {
        source = pkh;
        fee;
        counter;
        gas_limit = cost_of_manager_operation;
        storage_limit = Z.zero;
        operation = Reveal {public_key = pk; proof};
      }
  in
  let packed_contents_list =
    Alpha_context.Contents_list (Alpha_context.Single reveal)
  in
  sign_and_encode_operation branch sk packed_contents_list
