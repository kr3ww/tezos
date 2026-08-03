(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                           *)
(*****************************************************************************)

(** Baker daemons for the ZODA DAL tezt-cloud scenario.

    Sandbox-only sibling of {!Baker_helpers}: each baker runs its own L1 node
    (peered to the bootstrap), an [octez-baker] (agnostic) daemon, and — when
    [with_dal] — a ZODA DAL node in [--attester] mode for the baker's delegates
    (peered to the bootstrap ZODA node), whose RPC endpoint the daemon is given
    as its [--dal-node-endpoint]. This is the "real" attestation path (a daemon's
    monitor-attestable-slots worker), the alternative to the scenario-driven
    [bake_for] loop. See [dal-pq-notes/cloud-dal-zodal-port.md]. *)

type baker = {
  node : Node.t;
  dal_node : Zodal_node.t option;
  baker : Agnostic_baker.t;
  accounts : Baker_helpers.baker_account list;
}

(** [init_bakers cloud … ~baker_accounts next_agent] starts one baker (L1 node +
    daemon, plus a ZODA attester DAL node when [with_dal]) per entry of
    [baker_accounts], each on its own agent. *)
val init_bakers :
  Cloud.t ->
  data_dir:string option ->
  external_rpc:bool ->
  network:Network.t ->
  memtrace:bool ->
  ppx_profiling_verbosity:string option ->
  ppx_profiling_backends:string list ->
  with_dal:bool ->
  node_p2p_endpoint:string ->
  dal_node_p2p_endpoint:string option ->
  baker_accounts:Baker_helpers.baker_account list list ->
  (name:string -> Agent.t Lwt.t) ->
  baker list Lwt.t
