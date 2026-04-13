(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

open Ethereum_types

let root = "/evm/world_state"

type block_number = Current | Nth of Z.t

exception Invalid_block_structure of string

let post_v41_unsupported_function ~__FUNCTION__ =
  Invalid_argument (__FUNCTION__ ^ " is not supported for storage version >= 41")

module AccountInfo = Durable_storageV2.AccountInfo

let balance (state : Durable_storageV2.state) address =
  let open Lwt_result_syntax in
  let* answer = Durable_storageV2.read_opt (Account_info address) state in
  match answer with
  | Some info -> return info.balance
  | None -> (
      let* opt = Durable_storageV2.read_opt (Account_balance address) state in
      match opt with
      | Some v -> return v
      | None -> return (Ethereum_types.Qty Z.zero))

let nonce (state : Durable_storageV2.state) address =
  let open Lwt_result_syntax in
  let* answer = Durable_storageV2.read_opt (Account_info address) state in
  match answer with
  | Some info -> return @@ Some info.nonce
  | None -> Durable_storageV2.read_opt (Account_nonce address) state

let code (state : Durable_storageV2.state) address =
  let open Lwt_result_syntax in
  let default = Ethereum_types.Hex "" in
  let* account_opt = Durable_storageV2.read_opt (Account_info address) state in
  match account_opt with
  | Some info -> (
      let* opt = Durable_storageV2.read_opt (Code_value info.code_hash) state in
      match opt with Some v -> return v | None -> return default)
  | None -> (
      let* code_opt = Durable_storageV2.read_opt (Account_code address) state in
      match code_opt with
      | Some code -> return code
      | None -> (
          let* hash_opt =
            Durable_storageV2.read_opt (Account_code_hash address) state
          in
          match hash_opt with
          | None -> return default
          | Some hash -> (
              let* opt = Durable_storageV2.read_opt (Code_value hash) state in
              match opt with Some v -> return v | None -> return default)))

let current_block_number (state : Durable_storageV2.state) =
  let open Lwt_result_syntax in
  let* opt =
    Durable_storageV2.read_opt (Current_block_number L2_types.EVM) state
  in
  match opt with
  | Some n -> return n
  | None ->
      raise
      @@ Invalid_block_structure
           "Unexpected [None] value for [current_number]'s [answer]"

let current_block_hash (state : Durable_storageV2.state) =
  let open Lwt_result_syntax in
  let* bytes_opt =
    Durable_storageV2.read_opt (Current_block_hash L2_types.EVM) state
  in
  match bytes_opt with
  | Some bytes -> return (decode_block_hash bytes)
  | None -> failwith "No value found under %s" (root ^ "/blocks/current/hash")

let un_qty (Qty z) = z

let mock_block_hash = Block_hash (Hex (String.make 64 'a'))

let current_transactions_receipts block_hash storage_version
    (state : Durable_storageV2.state) =
  let open Lwt_result_syntax in
  if not (Storage_version.legacy_storage_compatible ~storage_version) then
    let* bytes_opt =
      Durable_storageV2.read_opt (Current_receipts L2_types.EVM) state
    in
    match bytes_opt with
    | None -> return []
    | Some bytes -> (
        match Rlp.decode bytes with
        | Ok (Rlp.List receipts_rlp) ->
            return
              (List.map
                 (fun rlp -> Transaction_receipt.of_rlp_item block_hash rlp)
                 receipts_rlp)
        | _ -> raise (Invalid_argument "Transaction receipts should be a list"))
  else raise (post_v41_unsupported_function ~__FUNCTION__)

let transaction_receipt (state : Durable_storageV2.state) ?block_hash tx_hash =
  let open Lwt_result_syntax in
  let* storage_version = Durable_storageV2.storage_version state in
  if not (Storage_version.legacy_storage_compatible ~storage_version) then
    let* block_hash = current_block_hash state in
    let* receipts =
      current_transactions_receipts block_hash storage_version state
    in
    return
      (List.find_opt
         (fun (receipt : Transaction_receipt.t) ->
           receipt.transactionHash = tx_hash)
         receipts)
  else
    (* We use a mock block hash to decode the rest of the receipt,
      so that we can get the number to query for the actual block
      hash (only if the block hash isn't already available). *)
    let block = Option.value block_hash ~default:mock_block_hash in
    let* opt_receipt =
      let* bytes_opt =
        Durable_storageV2.read_opt (Transaction_receipt tx_hash) state
      in
      match bytes_opt with
      | Some bytes -> return_some (Transaction_receipt.of_rlp_bytes block bytes)
      | None -> return_none
    in
    match block_hash with
    | Some _ ->
        (* Correct receipt *)
        return opt_receipt
    | None -> (
        (* Need to replace with correct block hash *)
        match opt_receipt with
        | Some temp_receipt ->
            let* bytes_opt =
              Durable_storageV2.read_opt
                (Block_by_number (L2_types.EVM, un_qty temp_receipt.blockNumber))
                state
            in
            let blockHash =
              match bytes_opt with
              | Some bytes -> decode_block_hash bytes
              | None ->
                  raise
                  @@ Invalid_block_structure
                       "Couldn't find block hash for receipt's block number"
            in
            let logs =
              List.map
                (fun (log : transaction_log) ->
                  {log with blockHash = Some blockHash})
                temp_receipt.logs
            in
            return_some {temp_receipt with blockHash; logs}
        | None -> return_none)

let current_transactions_objects ?block_hash storage_version
    (state : Durable_storageV2.state) =
  let open Lwt_result_syntax in
  if not (Storage_version.legacy_storage_compatible ~storage_version) then
    let* block_hash =
      match block_hash with
      | Some bh -> return bh
      | None ->
          let+ bh = current_block_hash state in
          bh
    in
    let* bytes_opt =
      Durable_storageV2.read_opt
        (Current_transactions_objects L2_types.EVM)
        state
    in
    match bytes_opt with
    | None -> return []
    | Some bytes -> (
        match Rlp.decode bytes with
        | Ok (Rlp.List objects_rlp) ->
            return
              (List.map
                 (fun rlp ->
                   Ethereum_types.legacy_transaction_object_from_rlp_item
                     (Some block_hash)
                     rlp)
                 objects_rlp)
        | _ -> raise (Invalid_argument "Transaction objects should be a list"))
  else raise (post_v41_unsupported_function ~__FUNCTION__)

let transaction_object (state : Durable_storageV2.state) tx_hash =
  let open Lwt_result_syntax in
  let* storage_version = Durable_storageV2.storage_version state in
  if not (Storage_version.legacy_storage_compatible ~storage_version) then
    let* transaction_objects =
      current_transactions_objects storage_version state
    in
    return
      (List.find_opt
         (fun (obj : Ethereum_types.legacy_transaction_object) ->
           obj.hash = tx_hash)
         transaction_objects)
  else
    (* We use a mock block hash to decode the rest of the receipt,
     so that we can get the number to query for the actual block
     hash. *)
    let mock_block_hash = Block_hash (Hex (String.make 64 'a')) in
    let* opt_object =
      let* bytes_opt =
        Durable_storageV2.read_opt (Transaction_object tx_hash) state
      in
      match bytes_opt with
      | Some bytes ->
          return_some
            (Ethereum_types.legacy_transaction_object_from_rlp
               (Some mock_block_hash)
               bytes)
      | None -> return_none
    in
    match opt_object with
    | Some temp_object ->
        let*? (blockNumber : quantity) =
          match temp_object.blockNumber with
          | None -> error_with "Unexpected null blockNumber in valid object"
          | Some n -> Ok n
        in
        let* bytes_opt =
          Durable_storageV2.read_opt
            (Block_by_number (L2_types.EVM, un_qty blockNumber))
            state
        in
        let blockHash =
          match bytes_opt with
          | Some bytes -> decode_block_hash bytes
          | None ->
              raise
              @@ Invalid_block_structure
                   "Couldn't find block hash for object's block number"
        in
        return_some {temp_object with blockHash = Some blockHash}
    | None -> return_none

let transaction_object_with_block_hash ?known_storage_version
    (state : Durable_storageV2.state) block_hash tx_hash =
  let open Lwt_result_syntax in
  let* storage_version =
    match known_storage_version with
    | Some v -> return v
    | None -> Durable_storageV2.storage_version state
  in
  if not (Storage_version.legacy_storage_compatible ~storage_version) then
    raise (post_v41_unsupported_function ~__FUNCTION__)
  else
    let* bytes_opt =
      Durable_storageV2.read_opt (Transaction_object tx_hash) state
    in
    match bytes_opt with
    | Some bytes ->
        return_some
          (Ethereum_types.legacy_transaction_object_from_rlp block_hash bytes)
    | None -> return_none

let full_transactions ?known_storage_version (state : Durable_storageV2.state)
    block_hash transactions =
  let open Lwt_result_syntax in
  match transactions with
  | TxHash hashes ->
      let+ objects =
        List.filter_map_es
          (transaction_object_with_block_hash
             ?known_storage_version
             state
             block_hash)
          hashes
      in
      TxFull objects
  | TxFull l -> return (TxFull l)

let populate_tx_objects ?known_storage_version (state : Durable_storageV2.state)
    ~full_transaction_object (block : legacy_transaction_object block) =
  let open Lwt_result_syntax in
  if full_transaction_object then
    let* transactions =
      full_transactions
        ?known_storage_version
        state
        (Some block.hash)
        block.transactions
    in
    return {block with transactions}
  else return block

let block_by_hash ?known_storage_version (state : Durable_storageV2.state)
    ~full_transaction_object block_hash =
  let open Lwt_result_syntax in
  let* storage_version =
    match known_storage_version with
    | Some v -> return v
    | None -> Durable_storageV2.storage_version state
  in
  if not (Storage_version.legacy_storage_compatible ~storage_version) then
    raise (post_v41_unsupported_function ~__FUNCTION__)
  else
    let* block_opt =
      let* bytes_opt =
        Durable_storageV2.read_opt
          (Block_by_hash (L2_types.EVM, block_hash))
          state
      in
      match bytes_opt with
      | Some bytes -> return_some (Ethereum_types.block_from_rlp bytes)
      | None -> return_none
    in
    match block_opt with
    | None -> raise @@ Invalid_block_structure "Couldn't decode bytes"
    | Some block -> populate_tx_objects state ~full_transaction_object block

let current_block ?known_storage_version (state : Durable_storageV2.state)
    ~full_transaction_object =
  let open Lwt_result_syntax in
  let* storage_version =
    match known_storage_version with
    | Some v -> return v
    | None -> Durable_storageV2.storage_version state
  in
  if not (Storage_version.legacy_storage_compatible ~storage_version) then
    let* block_opt =
      let* bytes_opt =
        Durable_storageV2.read_opt (Current_block L2_types.EVM) state
      in
      match bytes_opt with
      | Some bytes -> return_some (Ethereum_types.block_from_rlp bytes)
      | None -> return_none
    in
    let block =
      match block_opt with
      | Some block -> block
      | None ->
          raise
          @@ Invalid_block_structure "Couldn't decode bytes of current block"
    in
    if full_transaction_object then
      let* transaction_objects =
        current_transactions_objects
          ~block_hash:block.hash
          storage_version
          state
      in
      return {block with transactions = TxFull transaction_objects}
    else return block
  else
    let* block_hash = current_block_hash state in
    block_by_hash state ~full_transaction_object block_hash

let blocks_by_number (state : Durable_storageV2.state) ~full_transaction_object
    ~number =
  let open Lwt_result_syntax in
  let* storage_version = Durable_storageV2.storage_version state in
  if not (Storage_version.legacy_storage_compatible ~storage_version) then
    match number with
    | Current ->
        current_block
          ~known_storage_version:storage_version
          ~full_transaction_object
          state
    | Nth n ->
        let* (Qty current_number) = current_block_number state in
        if current_number = n then
          current_block
            ~known_storage_version:storage_version
            ~full_transaction_object
            state
        else raise (post_v41_unsupported_function ~__FUNCTION__)
  else
    let* (Ethereum_types.Qty level) =
      match number with
      | Nth i -> return @@ Ethereum_types.Qty i
      | Current -> current_block_number state
    in
    let* block_hash_opt =
      let* bytes_opt =
        Durable_storageV2.read_opt (Block_by_number (L2_types.EVM, level)) state
      in
      match bytes_opt with
      | Some bytes -> return_some (decode_block_hash bytes)
      | None -> return_none
    in
    match block_hash_opt with
    | None -> failwith "Block %a not found" Z.pp_print level
    | Some block_hash -> (
        let* block_opt =
          let* bytes_opt =
            Durable_storageV2.read_opt
              (Block_by_hash (L2_types.EVM, block_hash))
              state
          in
          match bytes_opt with
          | Some bytes -> return_some (Ethereum_types.block_from_rlp bytes)
          | None -> return_none
        in
        match block_opt with
        | None -> raise @@ Invalid_block_structure "Couldn't decode bytes"
        | Some block -> populate_tx_objects state ~full_transaction_object block
        )

let nth_block (state : Durable_storageV2.state) ~full_transaction_object n =
  blocks_by_number state ~full_transaction_object ~number:(Nth n)

let block_receipts_of_block (state : Durable_storageV2.state) block =
  let get_receipt_from_hash tx_hash =
    Lwt.map
      (function Ok receipt -> receipt | _ -> None)
      (transaction_receipt state ~block_hash:block.hash tx_hash)
  in
  let tx_hashes : hash list =
    match block.transactions with
    | TxHash tx_hashes -> tx_hashes
    | TxFull tx_objects ->
        (* This case should never happen, because there is no ways
           to ask for full objects when requestion block receipts. *)
        List.map (fun (obj : legacy_transaction_object) -> obj.hash) tx_objects
  in
  Lwt_list.filter_map_s get_receipt_from_hash tx_hashes

let block_receipts (state : Durable_storageV2.state) n =
  let number = Nth n in
  let open Lwt_result_syntax in
  let* block = blocks_by_number state ~full_transaction_object:false ~number in
  let*! receipts = block_receipts_of_block state block in
  Lwt.return_ok receipts

let base_fee_per_gas_opt (state : Durable_storageV2.state) =
  let open Lwt_result_syntax in
  Lwt.catch
    (fun () ->
      let* block = current_block state ~full_transaction_object:false in
      return block.baseFeePerGas)
    (function
      | Invalid_block_structure _ -> return_none | exn -> Lwt.reraise exn)

let base_fee_per_gas (state : Durable_storageV2.state) =
  let open Lwt_result_syntax in
  let* base_fee_per_gas = base_fee_per_gas_opt state in
  match base_fee_per_gas with
  | Some base_fee_per_gas -> return base_fee_per_gas
  | None ->
      Error_monad.failwith
        "Attempted to get the base fee per gas from a block which does not \
         have one."

let michelson_to_evm_gas_multiplier (state : Durable_storageV2.state) =
  let open Lwt_result_syntax in
  let* opt = Durable_storageV2.read_opt Michelson_to_evm_gas_multiplier state in
  match opt with Some v -> return v | None -> return 10L

let backlog (state : Durable_storageV2.state) =
  let open Lwt_result_syntax in
  let* opt = Durable_storageV2.read_opt Backlog state in
  match opt with Some v -> return v | None -> return Z.zero

let minimum_base_fee_per_gas_opt (state : Durable_storageV2.state) =
  Durable_storageV2.read_opt Minimum_base_fee_per_gas state

let minimum_base_fee_per_gas (state : Durable_storageV2.state) =
  Durable_storageV2.read Minimum_base_fee_per_gas state

let storage_at (state : Durable_storageV2.state) address (Qty pos) =
  let open Lwt_result_syntax in
  let pad32left0 s =
    let open Ethereum_types in
    (* Strip 0x *)
    let (Hex s) = hex_of_string s in
    let len = String.length s in
    (* This is a Hex string of 32 bytes, therefore the length is 64 *)
    String.make (64 - len) '0' ^ s
  in
  let index = Z.format "#x" pos |> pad32left0 in
  let* opt =
    Durable_storageV2.read_opt (Account_storage (address, index)) state
  in
  match opt with
  | Some hex -> return hex
  | None -> return (Ethereum_types.Hex (pad32left0 "0"))

let coinbase (state : Durable_storageV2.state) =
  let open Lwt_result_syntax in
  let* opt = Durable_storageV2.read_opt Sequencer_pool_address state in
  match opt with
  | Some addr -> return addr
  | None ->
      return
        (Address
           (Ethereum_types.hex_of_string
              "0x0000000000000000000000000000000000000000"))

let maximum_gas_per_transaction (state : Durable_storageV2.state) =
  let open Lwt_result_syntax in
  (* In future iterations of the kernel, the default value will be
     written to the storage. This default value will no longer need to
     be declared here. *)
  let* opt = Durable_storageV2.read_opt Maximum_gas_per_transaction state in
  match opt with
  | Some v -> return v
  | None -> return (Qty (Z.of_string "30_000_000"))

let da_fee_per_byte (state : Durable_storageV2.state) =
  Durable_storageV2.read Da_fee_per_byte state
