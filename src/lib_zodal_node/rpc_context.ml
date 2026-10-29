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

(* A JSON-only context. Some L1 RPCs — notably the manager-operation pass, from
   which the ZODA publication bundle is recovered (see {!L1_tracker}) — are read
   as raw JSON and decoded by hand, since the node does not link [proto_alpha] to
   decode the native binary operation encoding. Forcing JSON makes the L1 node
   answer with its self-describing operation encoding, which we can then walk. *)
let json_media_types = [Tezos_rpc_http.Media_type.json]

let make_json endpoint =
  let config = RPC.{default_config with endpoint} in
  new RPC.http_ctxt config json_media_types
