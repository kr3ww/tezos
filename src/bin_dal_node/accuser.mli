(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(** [run plugin node_ctxt rpc_ctxt ~attested_level] processes
    entrapment evidence for slot indices monitored by the DAL node.

    More notably, it:
    - fetches attestation operations for the attested block,
    - processes potential entrapments for each monitored slot,
    - injects entrapment evidence when found.
*)
val run :
  (module Dal_plugin.T) ->
  Node_context.t ->
  Rpc_context.t ->
  attested_level:int32 ->
  unit tzresult Lwt.t
