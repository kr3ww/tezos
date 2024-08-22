(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

type block_request =
  | Number of Ethereum_types.quantity
  | Hash of Ethereum_types.block_hash

let block_request_encoding =
  let open Data_encoding in
  union
    [
      case
        (Tag 0)
        ~title:"number"
        (obj2
           (req "kind" (constant "number"))
           (req "number" Ethereum_types.quantity_encoding))
        (function Number number -> Some ((), number) | _ -> None)
        (fun ((), number) -> Number number);
      case
        (Tag 1)
        ~title:"hash"
        (obj2
           (req "kind" (constant "number"))
           (req "hash" Ethereum_types.block_hash_encoding))
        (function Hash hash -> Some ((), hash) | _ -> None)
        (fun ((), hash) -> Hash hash);
    ]

let get_block get_evm_state store ~full_transaction_object request =
  let open Lwt_result_syntax in
  let find_block_in_store request =
    Evm_store.use store @@ fun conn ->
    match request with
    | Number n -> Evm_store.Blocks.find_with_level conn n
    | Hash h -> Evm_store.Blocks.find_with_hash conn h
  in
  let* block_opt = find_block_in_store request in
  let* evm_state = get_evm_state () in
  let read path =
    let*! res = Evm_state.inspect evm_state path in
    return res
  in
  match block_opt with
  | Some block ->
      (* TODO: Once the transaction objects are in the store, we need
         to change this line. *)
      Durable_storage.populate_tx_objects ~full_transaction_object read block
  | None -> (
      match request with
      | Number (Qty n) ->
          Durable_storage.nth_block ~full_transaction_object read n
      | Hash h -> Durable_storage.block_by_hash ~full_transaction_object read h)
