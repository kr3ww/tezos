(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Client_context

type command = full Tezos_clic.command

type network = [`Mainnet | `Testnet]

exception Version_not_found

let versions = Protocol_hash.Table.create 7

let get_versions () = Protocol_hash.Table.to_seq versions

let register name commands =
  let () = Format.printf "%s@." __LOC__ in
  let previous =
    Option.value ~default:(fun _network_opt -> [])
    @@ Protocol_hash.Table.find versions name
  in
  Protocol_hash.Table.replace versions name (fun network_opt ->
      commands network_opt @ previous network_opt)

let commands_for_version version =
  WithExceptions.Option.to_exn ~none:Version_not_found
  @@ Protocol_hash.Table.find versions version
