(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(** Origination of the per-account validator contract.

    Every implicit account in the PoC's "fully automatic" mode owns a
    KT1 carrying [Validator_template.script]. The KT1's initial
    storage holds [(owner, keys)] where [owner] is the implicit
    account's address (the only [SENDER] the admin entrypoints
    accept) and [keys] is the seed list of [(name, public_key)]
    pairs that the [%validate_manager] view authorizes. The protocol
    maintains a [tz1 → KT1] map in [Storage.Contract.Validator]; this
    module is the canonical writer of that map.

    Callers: the activation-time migration walker (one call per
    existing account) and the reveal-time apply path (one call per
    new account). Both wire-up commits land on top of this one. *)

(** [originate ctxt source ~keys] originates a fresh KT1 carrying
    [Validator_template.script] with initial storage built from
    [source] (as the contract's [owner]) and [keys] (the
    [%validate_manager] view's seed list, e.g.
    [[("default", pk)]] for a single-key account or
    [[("name1", pk1); ("name2", pk2)]] for multi-key). The
    [Implicit_hash.t → Contract_hash.t] mapping is written to
    [Storage.Contract.Validator] as a side-effect. Returns the
    updated context and the new validator's [KT1] hash.

    The origination uses [prepaid_bootstrap_storage:true] so the
    storage space is treated as already paid for; callers that need
    to charge fees should do so separately. *)
val originate :
  Raw_context.t ->
  Implicit_hash.t ->
  keys:(string * Signature.Public_key.t) list ->
  (Raw_context.t * Contract_hash.t) tzresult Lwt.t

(** [find ctxt source] returns the validator [KT1] mapped to [source],
    or [None] if [source] has no validator (e.g. unrevealed). *)
val find :
  Raw_context.t -> Implicit_hash.t -> Contract_hash.t option tzresult Lwt.t

(** [register_existing ctxt source kt1] writes the [source → kt1]
    mapping into [Storage.Contract.Validator] without originating a
    new contract. Used for accounts that already point at a
    user-managed validator (legacy [Validator_contract] opt-in case)
    to bring them into the new storage shape. Fails if the mapping
    already exists. *)
val register_existing :
  Raw_context.t ->
  Implicit_hash.t ->
  Contract_hash.t ->
  Raw_context.t tzresult Lwt.t

(** [update_keys ctxt source ~keys] re-renders the storage of the
    validator KT1 mapped to [source] with [keys] as the new
    authorized list, and writes it via
    [Contract_storage.update_script_storage]. Used to keep the
    validator's Michelson storage in sync with [Storage.Contract.Authenticator]
    state changes during the transition period (this helper is removed
    once [Update_authenticator] / the [Authenticator_repr.t] type
    disappear in later commits). Fails if [source] has no validator
    mapped. *)
val update_keys :
  Raw_context.t ->
  Implicit_hash.t ->
  keys:(string * Signature.Public_key.t) list ->
  Raw_context.t tzresult Lwt.t

(** [remap ctxt source kt1] rewrites the [source → kt1] mapping in
    [Storage.Contract.Validator] to point at a different KT1. Used
    when an account [Update_authenticator]s itself onto a different
    user-managed validator. Fails if [source] has no prior mapping. *)
val remap :
  Raw_context.t ->
  Implicit_hash.t ->
  Contract_hash.t ->
  Raw_context.t tzresult Lwt.t
