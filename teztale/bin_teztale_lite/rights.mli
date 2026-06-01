(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Per-level rights fetcher (on-demand, deduplicated, with HTTP timeout). *)

type t

val create : pool:Db.t -> sources:string list -> headers:Header_store.t -> t

(** [bootstrap t] fetches [/context/constants] to learn [blocks_per_cycle].
    Safe to call even if all sources are unreachable.  Returns once the
    constants call has completed (or all sources have failed). *)
val bootstrap : t -> unit Lwt.t

(** [ensure_level t ~level] guarantees the rights cache contains entries
    for [level] when the returned promise resolves, by issuing per-level
    [attestation_rights] + [baking_rights] HTTP fetches if not already
    cached.  Concurrent callers for the same level share one fetch.  After
    a failure, future calls for that level no-op for the lifetime of the
    process — the dependent persistence step is skipped. *)
val ensure_level : t -> level:int32 -> unit Lwt.t

(** Look up the proposer for [(level, round)] in the in-memory cache.
    Returns [None] if the level hasn't been fetched yet or the round has
    no proposer in the cached range. *)
val proposer :
  t -> level:int32 -> round:int32 -> Signature.Public_key_hash.t option

(** [iter_proposers_in_range t ~lo ~hi f] calls [f ~level ~round ~baker] for
    every cached [(level, round) -> baker] mapping with [lo <= level <= hi].
    Iteration order is unspecified. *)
val iter_proposers_in_range :
  t ->
  lo:int32 ->
  hi:int32 ->
  (level:int32 -> round:int32 -> baker:Signature.Public_key_hash.t -> unit) ->
  unit

(** Look up the endorser whose slot range contains [slot] at [level]. *)
val endorser :
  t -> level:int32 -> slot:int -> Signature.Public_key_hash.t option
