(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** RPC server of the post-quantum (ZODA) DAL node.

    For now it serves a single endpoint, [POST /slots], the on-demand
    counterpart of the [--publish-slots-regularly] producer: ZODA-encode a
    posted slot, cache it for dissemination, and return the publication
    commitment to publish on L1. *)

(** [start config ~parameters cache] launches the RPC server on
    [config.rpc_addr]. [POST /slots] ZODA-encodes a posted slot with
    [parameters], adds it to [cache] (so its proof vectors are disseminated once
    the publication is seen on L1), and returns the hexadecimal of its
    publication-commitment bundle — ready to pass to
    [octez-client publish dal commitment]. *)
val start :
  Configuration.t ->
  parameters:Tezos_crypto_zodal.Cryptobox.parameters ->
  Slot_cache.t ->
  Tezos_rpc_http_server.RPC_server.server tzresult Lwt.t

(** [shutdown server] stops the RPC server. *)
val shutdown : Tezos_rpc_http_server.RPC_server.server -> unit Lwt.t
