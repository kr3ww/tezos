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

(** The DAL parameters for a specific level, including the effective
    attestation lag which may differ from the protocol parameters during
    migration backfill. *)
type parameters_for_level = {
  dal : Constants_parametric_repr.dal;
  effective_attestation_lag : int;
      (** The attestation lag actually used for the skip list cell at this
          level. During normal operation, this equals [dal.attestation_lag].
          During protocol migrations where the lag decreases (e.g., 8 to 5),
          slots in the "migration window" are backfilled with intermediate
          lags. For example, if migration happens at level [n], slots at
          levels [n-7] through [n-4] get lags 8, 7, 6, 5 respectively. *)
}

(** [parameters ctxt level] returns the DAL parameters for a given [level],
    including the effective attestation lag.

    When [level] is a migration level, the [dal] field contains the constants
    of the protocol that ends at that level. If the level is greater than any
    protocol migration level, it returns the current protocol constants.

    The [effective_attestation_lag] field accounts for migration backfill
    where the actual lag used may differ from the protocol parameters. *)
val parameters :
  Raw_context.t -> Raw_level_repr.t -> parameters_for_level tzresult Lwt.t
