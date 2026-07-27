(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Persistent store for the rows and columns of published ZODA slots.

    A node persists every {!Tezos_crypto_zodal.Cryptobox.line} (a row or a
    column of the encoded square [Z]) it holds for a published slot, keyed by
    [(slot_id, kind, index)]. This is the durable counterpart of the producer's
    in-memory {!module:Slot_cache}: the cache holds the prover handle of a slot
    {e this node encoded}, whereas this store holds the individual lines a node
    {e received} on their gossip topics (ZODA step 7).

    {b Stored lines are verified.} Only messages that pass the step-8 gossip
    validation hook ([Message_validation.validate]: the per-line Merkle check
    {!Tezos_crypto_zodal.Cryptobox.verify_line} plus the π-index check) are
    persisted, so a stored line is the committed one. *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

(** The identity of a published slot: the L1 level at which its header was
    published and the slot index. *)
type slot_id = {published_level : int32; slot_index : int}

(** A handle on a line store rooted at some directory. *)
type t

(** [init ~root_dir] opens the line store rooted at [root_dir], creating the
    directory (and its parents) if needed. *)
val init : root_dir:string -> t tzresult Lwt.t

(** [root_dir store] is the directory backing [store]. *)
val root_dir : t -> string

(** [save store slot_id line] persists [line] under
    [(slot_id, Cryptobox.line_kind line, Cryptobox.line_index line)],
    overwriting any line already stored at that key. The write is atomic:
    a reader never observes a partially-written line. *)
val save : t -> slot_id -> Cryptobox.line -> unit tzresult Lwt.t

(** [find store slot_id ~kind ~index] reads back the line stored at that key,
    or [None] if none is stored. Fails if a stored line cannot be decoded. *)
val find :
  t ->
  slot_id ->
  kind:Cryptobox.line_kind ->
  index:int ->
  Cryptobox.line option tzresult Lwt.t

(** [mem store slot_id ~kind ~index] is whether a line is stored at that key. *)
val mem : t -> slot_id -> kind:Cryptobox.line_kind -> index:int -> bool Lwt.t

(** [count store slot_id ~kind] is the number of distinct lines of [kind]
    persisted for [slot_id] (0 if the slot is unknown). Useful to check
    whether enough lines are held to reconstruct a dimension. *)
val count : t -> slot_id -> kind:Cryptobox.line_kind -> int tzresult Lwt.t

(** [gc store ~below_level] removes from disk every slot's lines whose
    [published_level] is strictly below [below_level], returning [(pruned,
    failures)]: the number of slot directories removed and a [tztrace] per
    directory whose removal failed. It should be called with the {e line}
    retention floor ([finalized_level - Window.line_retention]) — deliberately
    much older than the [Window.publication_bundle_retention] floor at which the in-memory
    publication bundle/verdict GC and gossip validation drop data, so pruning never targets a
    still-gossip-acceptable slot and never races a concurrent {!save}.

    Never raises: [remove_dir] failures (e.g. an [ENOTEMPTY] from a concurrent
    write repopulating a directory mid-sweep) are caught and returned in
    [failures] rather than propagated, so a failed removal is retried on the next
    call instead of aborting head processing.

    Idempotent and self-healing: a level skipped while the node was down (or
    several levels at once after downtime) is still collected on the next call. *)
val gc : t -> below_level:int32 -> (int * tztrace list) tzresult Lwt.t
