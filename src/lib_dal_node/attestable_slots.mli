(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

(** [is_attestable_slot_with_traps shards_store traps_fraction pkh
    assigned_shard_indexes slot_id] checks whether the slot identified by [slot_id]
    is attestable for delegate [pkh] with respect to the traps mechanism.

    The function iterates over the delegate’s [assigned_shard_indexes], reads each
    corresponding stored shard share from [shards_store], and evaluates
    [Trap.share_is_trap] on it using [traps_fraction].  *)
val is_attestable_slot_with_traps :
  Store.Shards.t ->
  Q.t ->
  Signature.public_key_hash ->
  int trace ->
  Types.slot_id ->
  (bool, [> Errors.not_found | Errors.other]) result Lwt.t

(** [may_notify_attestable_slot_or_trap ctxt ~slot_id] checks, for each subscribed [pkh],
    whether all shards assigned to [pkh] at the attestation level corresponding to [~slot_id]
    are available; if so, it emits an event to that [pkh]’s stream. *)
val may_notify_attestable_slot_or_trap :
  Node_context.t -> slot_id:Types.slot_id -> unit tzresult Lwt.t

(** [may_notify_not_in_committee ctxt committee ~committee_level] checks, for each
    subscribed [pkh], whether the delegate is in the [committee] for [~committee_level].
    If so, it emits an event to that [pkh]'s stream. *)
val may_notify_not_in_committee :
  Node_context.t -> Committee_cache.committee -> committee_level:int32 -> unit

(** [notify_heartbeat ctxt] pushes a [Heartbeat] liveness event to every
    subscribed pkh's stream. *)
val notify_heartbeat : Node_context.t -> unit

(** [subscribe ctxt ~pkh] opens a [Resto_directory.Answer] stream that yields
    [Types.Attestable_event.t] values. The stream
    only emits items produced after subscription. *)
val subscribe :
  Node_context.t ->
  pkh:Signature.public_key_hash ->
  Types.Attestable_event.t Resto_directory.Answer.stream Lwt.t
