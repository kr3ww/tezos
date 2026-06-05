(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Mempool monitor instance for protocol 025 (PsUshuai). *)

include Mempool_monitor.Make (struct
  module Block_services =
    Tezos_client_025_PsUshuai.Protocol_client_context.Alpha_block_services

  let protocol_hash = Block_services.Next_proto.hash
end)
