(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Custom P2P observer that joins a Tezos chain's swarm using the real
    {!Distributed_db_message.t} wire protocol without any of the
    [Tezos_shell] state machinery. *)

(** Concrete instantiation of [P2p.t] used by this binary.  Exported so
    {!Router} can refer to the same connection type without duplicating the
    parametrization. *)
type net =
  (Distributed_db_message.t, Peer_metadata.t, Connection_metadata.t) P2p.t

type connection =
  ( Distributed_db_message.t,
    Peer_metadata.t,
    Connection_metadata.t )
  P2p.connection

type t

(** [create ~data_dir ~network ~listen_port ~expected_pow ~handle] opens an
    identity at [data_dir/identity.json] (generating it if missing),
    connects to the chain's swarm, and starts a receive loop that calls
    [handle] for every inbound message.  On every newly-established peer
    connection we kick the conversation with [Get_current_branch] and
    [Get_current_head]. *)
val create :
  data_dir:string ->
  network:Config_file.blockchain_network ->
  listen_port:int ->
  expected_pow:float ->
  handle:(net -> connection -> Distributed_db_message.t -> unit Lwt.t) ->
  t tzresult Lwt.t

val shutdown : t -> unit Lwt.t
