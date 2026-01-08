(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** [save_parameters ctxt constants_previous ~next_protocol_activation] is called
    when a new protocol is activated, that is at the end of the last block of its
    previous protocol. Therefore [next_protocol_activation] is the level of the
    last block of the previous protocol, alongside the protocol constants used
    for this protocol: [constant_previous].

    The activation level and the parameters are saved in the context. Note that
    it transforms {!Constants_parametric_previous_repr.dal} to
    {!Constants_parametric_repr.dal}, therefore it assumes that it can be
    transformed at migration time. If for a given protocol it's not possible,
    retrocompatible encoding needs to be introduced. *)
val save_parameters :
  Raw_context.t ->
  Constants_parametric_previous_repr.dal ->
  next_protocol_activation:Raw_level_repr.t ->
  Raw_context.t tzresult Lwt.t

(** [parameters ctxt level] returns the constants used for a given [level]. When
    [level] is a migration level, it returns the constants of the protocol that
    ends at that level. If the level is greater than any protocol migration
    level, it returns the current protocol constants. *)
val parameters :
  Raw_context.t ->
  Raw_level_repr.t ->
  Constants_parametric_repr.dal tzresult Lwt.t

(** [effective_attestation_lag ctxt published_level] returns the attestation lag
    that was actually used when creating the skip list cell for the given
    [published_level].

    During normal operation, this simply returns the [attestation_lag] from the
    protocol parameters in effect at [published_level].

    However, during protocol migrations where the attestation lag decreases
    (e.g., from 8 to 5), there is a "migration window" of slots that are
    backfilled into the skip list with intermediate lag values. For example,
    if migration happens at level [n], slots published at levels [n-7] through
    [n-4] are backfilled at level [n+1] with lags 8, 7, 6, 5 respectively.

    For slots in this migration window, the function computes the effective lag
    as [migration_level - published_level], which matches the lag that was
    actually used when inserting the cell into the skip list.

    For slots outside any migration window, this returns the same [attestation_lag]
    as would be found in the protocol parameters for that level. *)
val effective_attestation_lag :
  Raw_context.t -> Raw_level_repr.t -> int tzresult Lwt.t
