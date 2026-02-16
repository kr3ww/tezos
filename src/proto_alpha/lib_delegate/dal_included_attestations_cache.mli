(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

(** Cache for tracking which DAL slots have already been attested by each
    delegate, used to prevent a baker from redundantly attesting the same
    slot at multiple lag positions.

    A slot published at [published_level] is eligible for attestation at
    multiple consensus levels (one per lag in [attestation_lags]). Without
    this cache, a baker would include the same slot in every eligible
    attestation operation.

    The cache is a two-level map:
      [delegate_id -> published_level -> attestation_info]

    where [attestation_info] records the earliest on-chain attestation seen for
    that (delegate, published_level) pair: the consensus level at which it was
    attested ([attested_level]), the hash of the block that included it
    ([block_hash]), and the set of slot indices attested ([slots]). *)

open Baking_state_types

type t

(** [create ~attestation_lags ~number_of_slots] creates a new empty cache. *)
val create : attestation_lags:int list -> number_of_slots:int -> t

(** [should_attest t ~delegate_id ~published_level ~slot_index ~current_level
    ~predecessor_hash] determines whether the baker should include a DAL
    attestation for the given slot. *)
val should_attest :
  t ->
  delegate_id:Delegate_id.t ->
  published_level:int32 ->
  slot_index:int ->
  current_level:int32 ->
  predecessor_hash:Block_hash.t ->
  bool

(** [update_from_proposal t ~attested_level ~block_hash ~operations] updates
    the cache by extracting DAL attestations from the operations in a proposal. *)
val update_from_proposal :
  t ->
  attested_level:int32 ->
  block_hash:Block_hash.t ->
  operations:Protocol_client_context.Alpha_block_services.operation list list ->
  unit

val record_own_attestation :
  t ->
  delegate_id:Delegate_id.t ->
  published_level:int32 ->
  slot_index:int ->
  attested_level:int32 ->
  block_hash:Block_hash.t ->
  unit
