(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

type t = (module Protocol_rpc_directory_sig.S)

let plugins : t Protocol_hash.Table.t = Protocol_hash.Table.create 7

let register (plugin : t) =
  let module Plugin = (val plugin) in
  if Protocol_hash.Table.mem plugins Plugin.protocol then
    Format.kasprintf
      invalid_arg
      "The rollup node RPC protocol plugin for protocol %a is already \
       registered. Did you register it manually multiple times?"
      Protocol_hash.pp
      Plugin.protocol ;
  Protocol_hash.Table.add plugins Plugin.protocol plugin

let get protocol =
  Protocol_hash.Table.find plugins protocol
  |> Option.to_result ~none:[Protocol_plugins.Unsupported_protocol protocol]
