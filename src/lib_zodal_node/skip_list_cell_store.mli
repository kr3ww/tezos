(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** In-memory store of DAL confirmed-slots skip-list cells, keyed by cell hash.

    A smart-rollup node producing a DAL-page {e refutation} proof walks the
    protocol's confirmed-slots skip list cell by cell, asking the DAL node for
    each cell {e by its [Pointer_hash]} (step 15, Gap 1a — see
    [dal-pq-notes/step-15-refutation-game.md]). This store holds the cells the
    node tracked from L1 ({!L1_tracker.get_skip_list_cells}) so it can answer that
    walk through the [/plugin/<proto>/commitments_history/hash/<hash>] RPC.

    {b Opaque cells.} The ZODA node deliberately does not link [proto_alpha], so a
    cell is stored as the raw JSON L1 served — precisely [Slots_history.encoding]'s
    JSON form — never decoded here. The rollup node decodes it with its own
    [Dal_proto_client]. This is the 1a divergence from the KZG DAL node, which
    stores decoded cells in SQLite.

    The store is the faithful sibling of the KZG node's [Store.Skip_list_cells]
    ([src/lib_dal_node/]); kept in memory (cells are few and small) with a
    level-based GC ({!gc}) mirroring the line store's retention. *)

(** A handle on the in-memory cell store. *)
type t

(** [create ()] is a fresh, empty store. *)
val create : unit -> t

(** [add t ~level ~hash ~cell] records the opaque [cell] (JSON exactly as served
    by L1) under [hash] (the cell's [Pointer_hash] b58check string), tagging it
    with the finalized [level] it was tracked at so {!gc} can age it out. A cell
    hash is content-addressed, so re-adding the same [hash] is idempotent. *)
val add : t -> level:int32 -> hash:string -> cell:Data_encoding.json -> unit

(** [find t hash] is the stored cell JSON for [hash], or [None] if the node never
    tracked (or has GC'd) that cell. *)
val find : t -> string -> Data_encoding.json option

(** [gc t ~below_level] drops every cell tracked at a finalized level strictly
    below [below_level]. Called each finalized head with a retention floor far
    older than attestation (a refutation game may open long after confirmation —
    see {!Window.skip_list_cell_retention}). *)
val gc : t -> below_level:int32 -> unit
