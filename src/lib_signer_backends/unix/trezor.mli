(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Tezos Foundation <contact@tezos.foundation> *)
(*                                                                           *)
(*****************************************************************************)

module Signer_implementation : Client_keys.SIGNER

val commands : unit -> Client_context.full Tezos_clic.command list
