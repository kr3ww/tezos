(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

(** This module provides high-level utilities for initializing
    Tezos L1 nodes in both public and private network configurations,
    as used in Tezt cloud-based scenarios.

    It wraps the lower-level [Node] and [Node.Agent] modules with additional
    logic for snapshot handling, identity propagation, DAL configuration,
    "yes-crypto" simulation, and automatic bootstrapping behavior.
*)

(** Shortcut to create a "yes-wallet" for the given agent. *)
val yes_wallet : Agent.t -> Yes_wallet.t Lwt.t

val isolated_config :
  peers:string list -> network:Network.t -> delay:int -> Node.argument list

val isolated_args : string list -> Node.argument list

val number_of_bakers :
  snapshot:Snapshot_helpers.t ->
  network:Network.t ->
  Cloud.t ->
  Agent.t ->
  string ->
  int Lwt.t

(** [add_migration_offset_to_config ?migration_offset ~network node snapshot] adds an
    entry in the configuration file of [node] to trigger a UAU at level [?migration_offset]
    to upgrade to the next protocol of [~network]. This entry is is parametrised by the
    information obtained from [snapshot]. *)
val add_migration_offset_to_config :
  ?migration_offset:int -> network:Network.t -> Node.t -> string -> unit Lwt.t

val init_bootstrap_node_from_snapshot :
  ?migration_offset:int ->
  peers:string list ->
  Agent.t * Node.t * string ->
  Snapshot_helpers.t ->
  Network.t ->
  unit Lwt.t

(** Initialize an L1 node for the given configuration.

    If a [~snapshot] is provided and [?data_dir] is omitted, the node will be
    bootstrapped using the snapshot. Otherwise, a normal configuration
    initialization is used.

    In public networks, the node listens on all interfaces ([::]),
    whereas for private networks, it binds to [127.0.0.1]. *)
val init :
  ?config:Node.argument list ->
  ?arguments:Node.argument list ->
  ?data_dir:string ->
  ?identity_file:string ->
  ?dal_config:Tezos_crypto_dal_octez_dal_config.Dal_config.t ->
  ?env:string String_map.t ->
  rpc_external:bool ->
  name:string ->
  Network.t ->
  with_yes_crypto:bool ->
  snapshot:Snapshot_helpers.t ->
  ?peers:string list ->
  ?private_mode:bool ->
  ?migration_offset:int ->
  ?ppx_profiling:bool ->
  Cloud.t ->
  Agent.t ->
  Node.t Lwt.t
