(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Functori <contact@functori.com>                        *)
(*                                                                           *)
(* This module defines how tezt tests will interact with cast client.        *)
(* Cast is an ethereum client to interact with the node provided by Foundry  *)
(* https://book.getfoundry.sh/cast                                           *)
(*                                                                           *)
(*****************************************************************************)

let spawn arguments = Process.spawn "cast" arguments

let read ~contract =
  let l = ref [] in
  let ic_contract = open_in contract in
  (try
     while true do
       l := input_line ic_contract :: !l
     done
   with End_of_file -> ()) ;
  close_in ic_contract ;
  let str = String.concat "" (List.rev !l) in
  str

let spawn_command_and_read_string ?expect_failure arguments =
  let process = spawn arguments in
  let* data = Process.check_and_read_stdout ?expect_failure process in
  return (String.trim data)

let spawn_command_and_read_json_opt arguments decode =
  let* output = spawn_command_and_read_string arguments in
  let json = JSON.parse ~origin:"cast rpc" output in
  if JSON.is_null json then return None else json |> decode |> Lwt.return

let spawn_command_and_read_json ~err_msg command decode =
  let* opt = spawn_command_and_read_json_opt command decode in
  match opt with Some v -> return v | None -> failwith err_msg

let version () = spawn_command_and_read_string ["--version"]

let get_receipt ~endpoint ~tx =
  spawn_command_and_read_json_opt
    ["rpc"; "eth_getTransactionReceipt"; "--rpc-url"; endpoint; tx]
    (fun json -> Some (Transaction.transaction_receipt_of_json json))

let block_number ~endpoint =
  let* block_number =
    spawn_command_and_read_string ["block-number"; "--rpc-url"; endpoint]
  in
  return @@ int_of_string (String.trim block_number)

let balance ~account ~endpoint =
  let* balance =
    spawn_command_and_read_string ["balance"; "--rpc-url"; endpoint; account]
  in
  return @@ Wei.of_string balance

let get_block ~block_id ~endpoint =
  spawn_command_and_read_json
    ~err_msg:"Failed to decode getBlock answer"
    ["block"; block_id; "--rpc-url"; endpoint; "--json"]
    (fun json -> Some (Block.of_json json))

let transaction_get ~endpoint ~tx_hash =
  spawn_command_and_read_json_opt
    ["tx"; tx_hash; "--json"; "--rpc-url"; endpoint]
    (fun json -> Some (Transaction.transaction_object_of_json json))

let encode_method ~signature ?(arguments = []) () =
  let* data =
    spawn_command_and_read_string (["calldata"; signature] @ arguments)
  in
  return (String.trim data)

let call ?(expect_failure = false) ~endpoint ~address ?signature
    ?(arguments = []) () =
  let command =
    ["call"; "--rpc-url"; endpoint; address]
    @ Option.to_list signature @ arguments
  in
  spawn_command_and_read_string ~expect_failure command

type tx =
  | Deploy of string
  | CallTo of {
      signature : string option;
      arguments : string list;
      address : string;
    }

type command_tx = Send | Craft

let cast_transaction ?expect_failure ~source_private_key ?endpoint ?chain_id
    ?nonce ?value ?gas ?gas_price command tx =
  let arguments =
    match tx with
    | Deploy bin -> ["--create"; bin]
    | CallTo {signature; arguments; address} ->
        address :: (Option.to_list signature @ arguments)
  in
  let command =
    match command with Send -> ["send"; "--json"] | Craft -> ["mktx"]
  in
  let options =
    ["--legacy"; "--private-key"; source_private_key]
    @ Cli_arg.optional_arg "rpc-url" (fun s -> s) endpoint
    @ Cli_arg.optional_arg "chain" Int.to_string chain_id
    @ Cli_arg.optional_arg "nonce" Int.to_string nonce
    @ Cli_arg.optional_arg "value" Wei.to_string value
    @ Cli_arg.optional_arg "gas-limit" Int.to_string gas
    @ Cli_arg.optional_arg "gas-price" Int.to_string gas_price
    @ arguments
  in
  spawn_command_and_read_string ?expect_failure (command @ options)

let craft_tx ~source_private_key ~chain_id ~nonce ~value ~gas ~gas_price
    ~address ?signature ?(arguments = []) () =
  let tx = CallTo {signature; arguments; address} in
  let* encoded_tx =
    cast_transaction
      ~source_private_key
      ~chain_id
      ~nonce
      ~value
      ~gas
      ~gas_price
      Craft
      tx
  in
  return (String.sub encoded_tx 2 (String.length encoded_tx - 2))

let craft_deploy ~source_private_key bin =
  let contract = read ~contract:bin in
  let tx = Deploy contract in
  cast_transaction ~source_private_key Craft tx

let send ?(expect_failure = false) ~source_private_key ~endpoint ?chain_id
    ?nonce ?value ?gas ?gas_price ~address ?signature ?(arguments = []) () =
  let tx = CallTo {signature; arguments; address} in
  let* result =
    cast_transaction
      ~expect_failure
      ~source_private_key
      ~endpoint
      ?chain_id
      ?nonce
      ?value
      ?gas
      ?gas_price
      Send
      tx
  in
  if expect_failure then return result
  else
    let open JSON in
    let receipt = JSON.parse ~origin:"cast send" result in
    return (receipt |-> "transactionHash" |> as_string)

let deploy ~source_private_key ~endpoint ~bin =
  let contract = read ~contract:bin in
  let* result =
    cast_transaction ~source_private_key ~endpoint Send (Deploy contract)
  in
  let open JSON in
  let receipt = JSON.parse ~origin:"cast send --create" result in
  return
    ( receipt |-> "contractAddress" |> as_string,
      receipt |-> "transactionHash" |> as_string )
