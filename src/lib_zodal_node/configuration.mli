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

type t = {
  data_dir : string;  (** The path to the ZODA DAL node data directory. *)
  rpc_addr : string;
      (** The [host:port] the node's RPC server will listen to (unused until the
          RPC server lands; kept here so [config init] persists it). *)
  endpoint : string;
      (** The URI of a Tezos L1 node, e.g. [http://127.0.0.1:8732]. *)
  listen_addr : P2p_point.Id.t;  (** The TCP address bound by the P2P layer. *)
  public_addr : P2p_point.Id.t;
      (** The TCP address at which this instance can be reached by peers. *)
  peers : string list;  (** P2P peers ([host:port]) to connect to at startup. *)
  expected_pow : float;
      (** The expected proof-of-work difficulty for the peer identity. *)
  publish_slot : (int * string) option;
      (** When set to [(slot_index, content)], the node ZODA-encodes [content]
          for [slot_index] at startup and caches it, ready to disseminate once
          the matching [Publish_commitment] is seen on L1. A config-driven
          publish path for the shownet; the on-demand [POST /slots] RPC is
          future work. *)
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
