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
