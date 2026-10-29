(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Configuration of the post-quantum (ZODA) DAL node.

    At milestone M3 step 6b this carries what the daemon needs to connect to a
    Layer 1 node, follow the chain, and run the gossipsub/P2P data plane. The
    store, profiles and richer settings of the KZG node's
    {!Tezos_dal_node_lib.Configuration_file} are added in later steps. *)

type publish_slots_regularly = {
  frequency : int;
      (** Publish a dummy slot once every [frequency] finalized L1 levels. *)
  slot_index : int;  (** The slot index the dummy slots are published on. *)
  secret_key : Signature.Secret_key.t;
      (** The key that signs (and pays for) the [Publish_commitment]
          operations. *)
}

(** A ZODA DAL node runs in one of two modes, mirroring the KZG node's
    {!Tezos_dal_node_services.Types.profile}:

    - {!Bootstrap}: a peer-discovery hub. It joins {e all} topics so it is
      graftable, but keeps every gossipsub mesh degree at 0, so each [Graft] it
      receives is answered with a [Prune] carrying PX (peer-exchange) entries. It
      downloads no data and serves no verdict — it only helps producers and
      attesters discover one another. Incompatible with the controller
      (sub)profiles below.
    - {!Controller}: an operator/observer/attester node, configured with a
      {!Controller_profiles.t}. *)
type profile = Bootstrap | Controller of Controller_profiles.t

type t = {
  data_dir : string;  (** The path to the ZODA DAL node data directory. *)
  rpc_addr : string;
      (** The [host:port] the node's RPC server listens on (serves
          [POST /slots]). *)
  endpoint : string;
      (** The URI of a Tezos L1 node, e.g. [http://127.0.0.1:8732]. *)
  listen_addr : P2p_point.Id.t;  (** The TCP address bound by the P2P layer. *)
  public_addr : P2p_point.Id.t;
      (** The TCP address at which this instance can be reached by peers. *)
  peers : string list;  (** P2P peers ([host:port]) to connect to at startup. *)
  expected_pow : float;
      (** The expected proof-of-work difficulty for the peer identity. *)
  metrics_addr : P2p_point.Id.t option;
      (** When set, the [host:port] the node serves Prometheus metrics on
          (see {!Metrics} / {!Dal_metrics}). Unset means no metrics server. *)
  publish_slots_regularly : publish_slots_regularly option;
      (** When set, the node ZODA-encodes a dummy slot and injects its
          [Publish_commitment] operation on L1 once every [frequency] finalized
          levels, caching the slot so its proof vectors are disseminated when
          the publication is later seen on L1. Mirrors the KZG node's
          [--publish-slots-regularly]. *)
  profile : profile;
      (** The node's mode, selected at startup. It drives the gossip
          subscription and the [monitor/attestable_slots] verdict:

          - an [operator]/[observer] of slot index [s] subscribes to {e all} line
            topics (and the proof-vectors topic) of slot [s] — the whole square,
            one slot index ([dal-pq-notes/new-dal-parameters.md] §3);
          - an [attester] for delegate [pkh] subscribes to {e exactly} that
            delegate's per-cycle line-topic assignment [T_A] (fetched from L1's
            [topic_assignment]) across {e all} slots, and its verdict for [pkh]
            is restricted to those lines (HLP step 9-c);
          - a {!Bootstrap} node joins {e all} topics but with zero mesh degree, so
            it relays no data and only answers grafts with PX for peer discovery.

          Verdicts are emitted only for the profile's attesters; operator,
          observer and bootstrap nodes emit none. *)
}

(** [default_data_dir] is the default data directory ([~/.octez-dal-node]). *)
val default_data_dir : string

(** [default] is the default configuration. *)
val default : t

(** [profile_of_lists ~attesters ~operators ~observers] builds the controller
    (sub)profile from the CLI-provided delegate keys and slot indices. *)
val profile_of_lists :
  attesters:Signature.Public_key_hash.t list ->
  operators:int list ->
  observers:int list ->
  Controller_profiles.t

(** [is_bootstrap config] is [true] iff the node runs as a {!Bootstrap}
    peer-discovery hub. *)
val is_bootstrap : t -> bool

(** [controller_profile config] is the node's {!Controller_profiles.t}, or the
    empty profile for a {!Bootstrap} node (which serves no operator/observer slot
    and no attester). *)
val controller_profile : t -> Controller_profiles.t

val encoding : t Data_encoding.t

(** [config_file ~data_dir] is the path of the configuration file in
    [data_dir]. *)
val config_file : data_dir:string -> string

(** [identity_file config] is the path of the P2P identity file. *)
val identity_file : t -> string

(** [peers_file config] is the path of the persisted P2P peers file. *)
val peers_file : t -> string

(** [save ~allow_overwrite config] writes [config] to its configuration file,
    creating [config.data_dir] if needed. Fails if the file exists and
    [allow_overwrite] is [false]. *)
val save : allow_overwrite:bool -> t -> unit tzresult Lwt.t

(** [load ~data_dir] reads the configuration file from [data_dir]. *)
val load : data_dir:string -> t tzresult Lwt.t
