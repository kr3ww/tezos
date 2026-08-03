(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                           *)
(*****************************************************************************)

(** Helpers to set up post-quantum (ZODA) DAL nodes in tezt-cloud scenarios.

    Faithful sibling of {!Dal_node_helpers}, driving the ZODA node
    ({!Tezos.Zodal_node}) instead of the KZG one. MVP scope (sandbox-only): DAL
    producers and observers. The archiver role, teztale registration and
    Prometheus scraping are deferred — see
    [dal-pq-notes/cloud-dal-zodal-port.md]. *)

type observer = {
  node : Node.t;
  dal_node : Zodal_node.t;
  topic : [`Slot_indexes of int list | `Pkh of string];
}

type producer = {
  node : Node.t;
  dal_node : Zodal_node.t;
  client : Client.t;
  account : Account.key;
  is_ready : unit Lwt.t;
  slot_index : int;
}

(** [init_producer cloud … account i slot_index agent] starts an L1 node peered
    to the bootstrap, plus a ZODA DAL node with the [~observers:\[slot_index\]]
    role — the ZODA analog of the KZG observer-profile producer (it holds the
    full slot and broadcasts its lines on publication). When
    [publish_slots_regularly] is set, the node also self-publishes a dummy slot
    every that-many finalized levels. Readiness is not awaited; publication
    gates on [is_ready] instead (see {!producers_not_ready}). *)
val init_producer :
  Cloud.t ->
  data_dir:string option ->
  simulate_network:Network_simulation.t ->
  external_rpc:bool ->
  network:Network.t ->
  snapshot:Snapshot_helpers.t ->
  memtrace:bool ->
  ppx_profiling_verbosity:string option ->
  ppx_profiling_backends:string list ->
  node_p2p_endpoint:string ->
  dal_node_p2p_endpoint:string option ->
  ?publish_slots_regularly:int ->
  Account.key ->
  int ->
  int ->
  Agent.t ->
  producer Lwt.t

(** [produce_slot ~client ~producers ~producers_delay level i] posts a fresh
    unique slot to producer [i]'s ZODA node ([POST /slots], for dissemination)
    and injects its publish-commitment operation via [client], once every
    [producers_delay] levels. Pass the baking node's client as [client] so the
    operation is baked without waiting for cross-node propagation. *)
val produce_slot :
  client:Client.t ->
  producers:producer list ->
  producers_delay:int ->
  int ->
  int ->
  unit Lwt.t

(** [producers_not_ready ~producers] is [true] if any producer's DAL node has
    not finished starting (so the caller should defer publication). *)
val producers_not_ready : producers:producer list -> bool

(** [init_observer cloud … ~topic i agent] starts an L1 node peered to the
    bootstrap, plus a ZODA DAL node subscribed to [topic]: [~observers] for a
    list of slot indices, or [~attesters] for a single delegate. *)
val init_observer :
  Cloud.t ->
  data_dir:string option ->
  simulate_network:Network_simulation.t ->
  external_rpc:bool ->
  network:Network.t ->
  snapshot:Snapshot_helpers.t ->
  memtrace:bool ->
  ppx_profiling_verbosity:string option ->
  ppx_profiling_backends:string list ->
  node_p2p_endpoint:string ->
  dal_node_p2p_endpoint:string option ->
  topic:[`Slot_indexes of int list | `Pkh of string] ->
  int ->
  Agent.t ->
  observer Lwt.t
