(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

(** The DAL attestable slots worker keeps per-delegate subscriptions to
    the DAL node’s streaming RPC [GET /profiles/<pkh>/monitor/attestable_slots)].
    Each stream emits attestable slots events as soon as a delegate’s shards for a
    published level become fully available or when we know the delegate is not in
    a particular DAL committee.

    Incoming events are folded into an in-memory cache keyed by attested level
    (published_level + attestation_lag) and delegate id. For each (attested_level,
    delegate), the worker maintains a boolean bitset of attestable slots.
    This cache is filled continuously and independently of the baker’s main
    loop so that consensus code never waits on the network.

    When the baker asks for attestable slots at level L for a set of delegates,
    the worker:
    - reconciles subscriptions with that set (subscribing for new delegates);
    - prunes cached entries strictly older than L to keep memory bounded;
    - returns an immediate "snapshot" from the cache (falling back to the static
    RPC to get the attestable slots).

    The worker's purpose is to decouple the critical consensus path from DAL
    RPC latency: streams advance in the background, therefore the cache can serve
    DAL information instantly.
*)

open Baking_state_types

(** {1 Datatypes} *)

(* An association list between delegates and promises for their DAL attestations
   at some level (as obtained through the [get_attestable_slots] RPC). See usage
   in {!level_state}. *)
type dal_attestable_slots =
  (Delegate_id.t
  * Tezos_dal_node_services.Types.attestable_slots tzresult Lwt.t)
  list

type t

(** {1 RPC utilities} *)

(** [dal_attestable_slots ctxt ~attestation_level delegate_ids] calls the DAL
    node RPC GET /profiles/<pkh>/attested_levels/<level>/attestable_slots/<pkh>
    for each of the delegates in [delegate_ids] and returns the corresponding
    promises. *)
val dal_attestable_slots :
  Tezos_rpc.Context.generic ->
  attestation_level:int32 ->
  Baking_state_types.Delegate_id.t list ->
  dal_attestable_slots

(** {1 Accessors} *)

(** [get_dal_attestable_slots t ctxt ~attestation_level delegate_ids]
    returns, for each delegate, the current bitset for attested level
    [~attestation_level] + 1 and its [published_level]. *)
val get_dal_attestable_slots :
  t ->
  Tezos_rpc.Context.generic ->
  attestation_level:int32 ->
  Delegate_id.t list ->
  dal_attestable_slots Lwt.t

(** {1 Constructors} *)

(** [create ~attestation_lag ~number_of_slots] creates a new worker state. This
    does not start any background thread, as streams are opened lazily when
    someone asks for attestable slots via [get_dal_attestable_slots]. *)
val create : attestation_lag:int -> number_of_slots:int -> t

(** [shutdown_worker state] stops all active delegate subscriptions and clears
    the worker’s in-memory state. The worker will no longer hold any references
    to live streams and the cache will become empty. *)
val shutdown_worker : t -> unit Lwt.t
