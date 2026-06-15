(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Tezos Foundation <contact@tezos.foundation> *)
(*                                                                           *)
(*****************************************************************************)

module Signer_implementation : Client_keys.SIGNER

val list_connected : Client_context.full -> unit tzresult Lwt.t

val commands : unit -> Client_context.full Tezos_clic.command list
