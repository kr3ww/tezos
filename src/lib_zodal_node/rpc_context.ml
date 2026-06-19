(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** RPC context to talk to the Layer 1 node, mirroring the KZG node's
    [Rpc_context]. Data is exchanged as binary for efficiency. *)

type t = Tezos_rpc.Context.generic

let media_types = [Tezos_rpc_http.Media_type.octet_stream]

module RPC = Tezos_rpc_http_client_unix.RPC_client_unix

let make endpoint =
  let config = RPC.{default_config with endpoint} in
  new RPC.http_ctxt config media_types
