(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Bounded in-memory ring of recent block headers, used to serve good-citizen
    replies to [Get_block_headers], [Get_current_head], and
    [Get_predecessor_header]. *)

type t

val create : capacity:int -> t

(** [add t hash hdr] inserts [hdr] indexed by [hash] if not already present.
    May evict the oldest entry to keep the store within capacity. *)
val add : t -> Block_hash.t -> Block_header.t -> unit

val find : t -> Block_hash.t -> Block_header.t option

(** Hash and header of the highest-level block we have seen, if any. *)
val current : t -> (Block_hash.t * Block_header.t) option

(** [predecessor t hash offset] walks [offset] predecessors back from [hash]
    and returns the resulting header, or [None] if the walk runs out of known
    ancestors. *)
val predecessor : t -> Block_hash.t -> int -> Block_header.t option

val size : t -> int

(** Hash and header of the lowest-level block we have stored, if any.  Used
    as the terminator ("caboose") for sparse locator responses to
    [Get_current_branch]. *)
val caboose : t -> (Block_hash.t * Block_header.t) option
