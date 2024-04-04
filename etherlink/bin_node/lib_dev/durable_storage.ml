(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(* Copyright (c) 2024 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

open Ethereum_types

module type READER = sig
  val read : Durable_storage_path.path -> bytes option tzresult Lwt.t
end

module Make (Reader : READER) = struct
  let inspect_durable_and_decode_opt path decode =
    let open Lwt_result_syntax in
    let* bytes = Reader.read path in
    match bytes with
    | Some bytes -> return_some (decode bytes)
    | None -> return_none

  let inspect_durable_and_decode path decode =
    let open Lwt_result_syntax in
    let* res_opt = inspect_durable_and_decode_opt path decode in
    match res_opt with Some res -> return res | None -> failwith "null"

  exception Invalid_block_structure of string

  exception Invalid_block_index of Z.t

  let block_number n =
    let open Lwt_result_syntax in
    match n with
    (* This avoids an unecessary service call in case we ask a block's number
       with an already expected/known block number [n]. *)
    | Durable_storage_path.Block.Nth i ->
        return @@ Ethereum_types.Block_height i
    | Durable_storage_path.Block.Current -> (
        let+ answer = Reader.read Durable_storage_path.Block.current_number in
        match answer with
        | Some bytes ->
            Ethereum_types.Block_height (Bytes.to_string bytes |> Z.of_bits)
        | None ->
            raise
            @@ Invalid_block_structure
                 "Unexpected [None] value for [current_number]'s [answer]")

  let current_block_number () = block_number Durable_storage_path.Block.Current

  let un_qty (Qty z) = z

  let transaction_receipt tx_hash =
    let open Lwt_result_syntax in
    (* We use a mock block hash to decode the rest of the receipt,
       so that we can get the number to query for the actual block
       hash. *)
    let mock_block_hash = Block_hash (Hex (String.make 64 'a')) in
    let* opt_receipt =
      inspect_durable_and_decode_opt
        (Durable_storage_path.Transaction_receipt.receipt tx_hash)
        (Ethereum_types.transaction_receipt_from_rlp mock_block_hash)
    in
    match opt_receipt with
    | Some temp_receipt ->
        let+ blockHash =
          inspect_durable_and_decode
            (Durable_storage_path.Indexes.block_by_number
               (Nth (un_qty temp_receipt.blockNumber)))
            decode_block_hash
        in
        let logs =
          List.map
            (fun (log : transaction_log) ->
              {log with blockHash = Some blockHash})
            temp_receipt.logs
        in
        Some {temp_receipt with blockHash; logs}
    | None -> return_none

  let transaction_object tx_hash =
    let open Lwt_result_syntax in
    (* We use a mock block hash to decode the rest of the receipt,
       so that we can get the number to query for the actual block
       hash. *)
    let mock_block_hash = Block_hash (Hex (String.make 64 'a')) in
    let* opt_object =
      inspect_durable_and_decode_opt
        (Durable_storage_path.Transaction_object.object_ tx_hash)
        (Ethereum_types.transaction_object_from_rlp mock_block_hash)
    in
    match opt_object with
    | Some temp_object ->
        let+ blockHash =
          inspect_durable_and_decode
            (Durable_storage_path.Indexes.block_by_number
               (Nth (un_qty temp_object.blockNumber)))
            decode_block_hash
        in
        Some {temp_object with blockHash}
    | None -> return_none

  let transaction_object_with_block_hash block_hash tx_hash =
    inspect_durable_and_decode_opt
      (Durable_storage_path.Transaction_object.object_ tx_hash)
      (Ethereum_types.transaction_object_from_rlp block_hash)

  let full_transactions block_hash transactions =
    let open Lwt_result_syntax in
    match transactions with
    | TxHash hashes ->
        let+ objects =
          List.filter_map_es
            (transaction_object_with_block_hash block_hash)
            hashes
        in
        TxFull objects
    | TxFull _ -> return transactions

  let populate_tx_objects ~full_transaction_object block =
    let open Lwt_result_syntax in
    if full_transaction_object then
      let* transactions = full_transactions block.hash block.transactions in
      return {block with transactions}
    else return block

  let blocks_by_number ~full_transaction_object ~number =
    let open Lwt_result_syntax in
    let* (Ethereum_types.Block_height level) = block_number number in
    let* block_hash_opt =
      inspect_durable_and_decode_opt
        (Durable_storage_path.Indexes.block_by_number (Nth level))
        decode_block_hash
    in
    match block_hash_opt with
    | None -> raise @@ Invalid_block_index level
    | Some block_hash -> (
        let* block_opt =
          inspect_durable_and_decode_opt
            (Durable_storage_path.Block.by_hash block_hash)
            Ethereum_types.block_from_rlp
        in
        match block_opt with
        | None -> raise @@ Invalid_block_structure "Couldn't decode bytes"
        | Some block -> populate_tx_objects ~full_transaction_object block)

  let current_block ~full_transaction_object =
    blocks_by_number
      ~full_transaction_object
      ~number:Durable_storage_path.Block.Current

  let nth_block ~full_transaction_object n =
    blocks_by_number
      ~full_transaction_object
      ~number:Durable_storage_path.Block.(Nth n)

  let nth_block_hash n =
    let number = Durable_storage_path.Block.(Nth n) in
    inspect_durable_and_decode_opt
      (Durable_storage_path.Indexes.block_by_number number)
      decode_block_hash

  let block_by_hash ~full_transaction_object block_hash =
    let open Lwt_result_syntax in
    let* block_opt =
      inspect_durable_and_decode_opt
        (Durable_storage_path.Block.by_hash block_hash)
        Ethereum_types.block_from_rlp
    in
    match block_opt with
    | None -> raise @@ Invalid_block_structure "Couldn't decode bytes"
    | Some block -> populate_tx_objects ~full_transaction_object block

  let chain_id () =
    inspect_durable_and_decode Durable_storage_path.chain_id decode_number

  let base_fee_per_gas () =
    inspect_durable_and_decode
      Durable_storage_path.base_fee_per_gas
      decode_number

  let kernel_version () =
    inspect_durable_and_decode
      Durable_storage_path.kernel_version
      Bytes.to_string

  let kernel_root_hash () =
    inspect_durable_and_decode_opt
      Durable_storage_path.kernel_root_hash
      Bytes.to_string

  let num_of_block_previous () =
    let open Lwt_result_syntax in
    let* size = Reader.read Durable_storage_path.previous_num_of_block in

    match size with
    | Some bytes -> Lwt.return_ok (Bytes.to_string bytes |> Z.of_bits)
    | None ->
        raise
        @@ Invalid_block_structure
             "Unexpected [None] value for [num_of_block]'s [answer]"

  type error += Out_of_range

  let gen ?block_param address ~ws ~ps =
    let open Lwt_result_syntax in
    match block_param with
    | Some (Hash_param (Block_height block_number)) ->
        let* (Block_height current) = current_block_number () in
        let* size = num_of_block_previous () in
        let start = Z.max Z.zero (Z.sub current size) in

        if block_number < start || block_number > current then
          Lwt.return_error (TzTrace.make Out_of_range)
        else
          let rec aux block_number =
            if block_number >= current then ws address
            else
              let* answer = ps address block_number in

              match answer with
              | Some b -> Lwt.return_ok b
              | None -> aux (Z.succ block_number)
          in

          aux (Z.succ block_number)
    | _ -> ws address

  let previous_balance address block_number =
    let open Lwt_result_syntax in
    let* answer =
      Reader.read
        (Durable_storage_path.Old_accounts.balance address block_number)
    in
    match answer with
    | Some bytes ->
        Lwt.return_ok
          (Some (bytes |> Bytes.to_string |> Z.of_bits |> quantity_of_z))
    | None -> Lwt.return_ok None

  let last_balance address =
    let open Lwt_result_syntax in
    let+ answer = Reader.read (Durable_storage_path.Accounts.balance address) in
    match answer with
    | Some bytes ->
        Bytes.to_string bytes |> Z.of_bits |> Ethereum_types.quantity_of_z
    | None -> Ethereum_types.Qty Z.zero

  let balance = gen ~ws:last_balance ~ps:previous_balance

  let previous_nonce address block_number =
    let open Lwt_result_syntax in
    let* answer =
      Reader.read (Durable_storage_path.Old_accounts.nonce address block_number)
    in
    match answer with
    | Some bytes ->
        Lwt.return_ok
          (Some (Some (bytes |> Bytes.to_string |> Z.of_bits |> quantity_of_z)))
    | None -> Lwt.return_ok None

  let last_nonce address =
    let open Lwt_result_syntax in
    let+ answer = Reader.read (Durable_storage_path.Accounts.nonce address) in
    answer
    |> Option.map (fun bytes ->
           bytes |> Bytes.to_string |> Z.of_bits |> Ethereum_types.quantity_of_z)

  let nonce = gen ~ws:last_nonce ~ps:previous_nonce

  let previous_code address block_number =
    let open Lwt_result_syntax in
    let* answer =
      Reader.read (Durable_storage_path.Old_accounts.code address block_number)
    in
    match answer with
    | Some bytes ->
        Lwt.return_ok
          (Some
             (bytes |> Hex.of_bytes |> Hex.show |> Ethereum_types.hex_of_string))
    | None -> Lwt.return_ok None

  let last_code address =
    let open Lwt_result_syntax in
    let+ answer = Reader.read (Durable_storage_path.Accounts.code address) in
    match answer with
    | Some bytes ->
        bytes |> Hex.of_bytes |> Hex.show |> Ethereum_types.hex_of_string
    | None -> Ethereum_types.Hex ""

  let code = gen ~ws:last_code ~ps:previous_code

  let previous_storage address block_number ~index =
    let open Lwt_result_syntax in
    let* answer =
      Reader.read
        (Durable_storage_path.Old_accounts.storage address index block_number)
    in
    match answer with
    | Some bytes ->
        Lwt.return_ok
          (Some
             (bytes |> Hex.of_bytes |> Hex.show |> Ethereum_types.hex_of_string))
    | None -> Lwt.return_ok None

  let last_storage address ~index ~z =
    let open Lwt_result_syntax in
    let+ answer =
      Reader.read (Durable_storage_path.Accounts.storage address index)
    in
    match answer with
    | Some bytes ->
        Bytes.to_string bytes |> Hex.of_string |> Hex.show
        |> Ethereum_types.hex_of_string
    | None -> Ethereum_types.Hex z

  let storage_at (Qty pos) =
    let pad32left0 s =
      let open Ethereum_types in
      (* Strip 0x *)
      let (Hex s) = hex_of_string s in
      let len = String.length s in
      (* This is a Hex string of 32 bytes, therefore the length is 64 *)
      String.make (64 - len) '0' ^ s
    in
    let index = Z.format "#x" pos |> pad32left0 in
    gen
      ~ws:(last_storage ~index ~z:(pad32left0 "0"))
      ~ps:(previous_storage ~index)

  let string_to_time str =
    let open Str in
    let reg = regexp "^[0-9]+" in
    let _ = search_forward reg str 0 in
    let regint = Z.of_string (matched_string str) in

    let reg = regexp "[a-z]+$" in
    let _ = search_forward reg str 0 in
    let regchar = matched_string str in

    match regchar with
    | "s" -> Z.mul regint (Z.of_int 1_000_000_000)
    | "ms" -> Z.mul regint (Z.of_int 1_000_000)
    | "us" -> Z.mul regint (Z.of_int 1_000)
    | "ns" -> regint
    | _ -> Z.zero

  let find_matches text =
    let open Str in
    let regexp = regexp "[0-9]+[a-z]+" in
    let rec loop acc start =
      try
        let _ = search_forward regexp text start in
        let match_str = matched_string text in
        loop (match_str :: acc) (match_end ())
      with
      | Not_found -> List.rev acc
      | Failure _ -> List.rev acc
    in
    let l = loop [] 0 in
    Z.min
      (Z.of_int 10_000_000_000) (* 10s *)
      (List.fold_left (fun acc i -> Z.add acc (string_to_time i)) Z.zero l)

  type error += Tx_not_found

  let get_all address block_param =
    let open Lwt_result_syntax in
    let* balance = balance address ~block_param in
    let* answer = nonce address ~block_param in
    let nonce = match answer with Some n -> n | None -> Qty Z.zero in
    let* code = code address ~block_param in

    Lwt.return_ok
      ( address_to_string address,
        {balance; nonce; code; storage = [("", Hex "")]} )

  let get_prestate_transaction transaction_hash =
    let open Lwt_result_syntax in
    let* opt_receipt = transaction_receipt transaction_hash in

    match opt_receipt with
    | Some tx ->
        let address_list = (**find all address touched by this tx*)
          List.map (fun (i : transaction_log) -> i.address) tx.logs
        in

        let (Qty block_number) = tx.blockNumber in
        let block_number = Z.pred block_number in
        let address_from = tx.from in

        let rec aux = function
          | addr :: tl ->
              let* (r : string * prestate_tracer_elem) =
                get_all addr (Hash_param (Block_height block_number))
              in
              let* (a : (string * prestate_tracer_elem) list) = aux tl in
              Lwt.return_ok (r :: a)
          | [] -> Lwt.return_ok []
        in

        let list =
          match tx.to_ with
          | Some addr -> address_from :: addr :: address_list
          | None -> address_from :: address_list
        in

        let* res = aux list in

        Lwt.return_ok (PrestateT res)
    | None -> Lwt.return_error (TzTrace.make Tx_not_found)

  let get_call_trace_transaction transaction_hash _only_top_call =
    let open Lwt_result_syntax in
    let* opt_receipt = transaction_receipt transaction_hash in
    match opt_receipt with
    | Some _tx ->
        Lwt.return_ok
          (CallT
             {
               call_type = Call;
               from = Address (Hex "");
               to_ = None;
               value = Qty Z.zero;
               gas = Qty Z.zero;
               gasUsed = Qty Z.zero;
               input = Hex "";
               output = Hex "";
               error = None;
               revert_reason = None;
               calls =
                 [
                   {
                     call_type = Call;
                     from = Address (Hex "");
                     to_ = None;
                     value = Qty Z.zero;
                     gas = Qty Z.zero;
                     gasUsed = Qty Z.zero;
                     input = Hex "";
                     output = Hex "";
                     error = None;
                     revert_reason = None;
                     calls = [];
                   };
                 ];
             })
    | None -> Lwt.return_error (TzTrace.make Tx_not_found)

  let trace_transaction transaction_hash trace_param =
    (* TODO : handle timeout*)
    let _timeout = find_matches trace_param.timeout in

    match trace_param.tracer with
    | CallTracer ->
        get_call_trace_transaction
          (Hash transaction_hash)
          trace_param.tracer_config.only_top_call
    | PrestateTracer -> get_prestate_transaction (Hash transaction_hash)
end
