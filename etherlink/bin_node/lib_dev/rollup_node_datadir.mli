(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** Access primitives for the rollup node's data directory. *)

(** [init ~rollup_node_data_dir] opens the rollup node's SQLite store
    in read-only mode. *)
val init :
  rollup_node_data_dir:string ->
  Octez_smart_rollup_node_store.Store.ro tzresult Lwt.t

(** [close store] closes the store. *)
val close : Octez_smart_rollup_node_store.Store.ro -> unit Lwt.t

(** [open_irmin_context ~rollup_node_data_dir] opens the rollup node's
    irmin context directory in read-only mode. *)
val open_irmin_context :
  rollup_node_data_dir:string -> Pvm.Context.ro_index tzresult Lwt.t

(** [fetch_l2_block_info store level] reads the L2 block at [level]
    from the rollup node's SQLite store and returns the context hash
    and the raw inbox messages.

    Returns [None] if no L2 block exists at [level]. *)
val fetch_l2_block_info :
  Octez_smart_rollup_node_store.Store.ro ->
  int32 ->
  (Smart_rollup_context_hash.t * string list) option tzresult Lwt.t

(** {2 Blueprint chunk parsing}

    These functions parse External blueprint chunk messages from raw
    inbox messages. Used for Sequencer mode support where multiple
    blueprints may be present in a single L1 block. *)

(** [parse_and_group_blueprint_chunks messages] parses External blueprint
    chunk messages from raw inbox messages, groups them by blueprint number,
    sorts by blueprint number, and returns a list of
    [(timestamp, payload)] pairs.

    Returns an empty list if no blueprint chunks are found. *)
val parse_and_group_blueprint_chunks :
  string list -> (Time.Protocol.t * Blueprint_types.payload) list

(** [fetch_blueprints_at_level store level] reads the inbox messages for
    the L2 block at [level] from the rollup node's SQLite store, filters
    for blueprint chunks, groups them by blueprint number, and returns
    a list of [(timestamp, payload)] pairs for all blueprints found.

    Returns an empty list if no L2 block or no blueprint chunks exist
    at [level]. *)
val fetch_blueprints_at_level :
  Octez_smart_rollup_node_store.Store.ro ->
  int32 ->
  (Time.Protocol.t * Blueprint_types.payload) list tzresult Lwt.t
