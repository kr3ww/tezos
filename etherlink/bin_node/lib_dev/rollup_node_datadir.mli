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
