(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

module RPC : sig
  (** [chain_id base] returns the L1 chain identifier. *)
  val chain_id : string -> string tzresult Lwt.t

  (** [current_l1_level base] returns the current L1 level. *)
  val current_l1_level : string -> int tzresult Lwt.t

  (** [micheline_view ~chain_id ~contract ~view ~decode base] returns the decoded
      view of a smart contract. *)
  val micheline_view :
    chain_id:string ->
    contract:string ->
    view:string ->
    decode:(Tezos_micheline.Micheline_parser.node -> 'a) ->
    string ->
    'a tzresult Lwt.t

  (** [storage ~contract ~decode base] returns the decoded storage of a smart
      contract. *)
  val storage :
    contract:string ->
    decode:(Tezos_micheline.Micheline_parser.node -> 'a) ->
    string ->
    'a tzresult Lwt.t
end
