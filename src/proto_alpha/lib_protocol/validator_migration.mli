(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(** Activation-time migration that originates a per-account validator
    KT1 for every existing implicit account. Mirrors
    [Liquidity_baking_migration.init] in spirit: walks the contract
    index, derives seed keys for each implicit account from the
    legacy [Authenticator] / [Manager] storage, and writes both the
    new KT1 and the [tz1 → KT1] mapping in
    [Storage.Contract.Validator] via [Validator_origination].

    Idempotent against entries already populated by
    [Authenticator.apply_reveal] (e.g. an account that gets revealed
    inside the same activation step): if a validator is already
    mapped, the walker leaves it alone. *)
val init :
  Raw_context.t ->
  (Raw_context.t * Migration_repr.origination_result list) tzresult Lwt.t
