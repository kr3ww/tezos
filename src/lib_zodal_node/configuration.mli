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
  publish_slots_regularly : publish_slots_regularly option;
      (** When set, the node ZODA-encodes a dummy slot and injects its
          [Publish_commitment] operation on L1 once every [frequency] finalized
          levels, caching the slot so its proof vectors are disseminated when
          the publication is later seen on L1. Mirrors the KZG node's
          [--publish-slots-regularly]. *)
  attesters : Signature.Public_key_hash.t list;
      (** The delegates this node serves as a DAL attester (HLP step 9-c). When
          non-empty, the node fetches each delegate's per-cycle line-topic
          assignment [T_A] from L1 ([topic_assignment]) and subscribes to {e
          exactly} the union of their assigned line topics, and its
          [monitor/attestable_slots] verdict for a delegate is restricted to
          that delegate's assigned lines. When empty, the node falls back to the
          fixed full subscription and a node-global verdict (the "first-e2e
          shortcut" of [dal-pq-notes/attestation-interface.md]). *)
}

(** [default_data_dir] is the default data directory ([~/.octez-dal-node]). *)
val default_data_dir : string

(** [default] is the default configuration. *)
val default : t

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
