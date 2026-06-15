(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(** Activation-time migration that installs a per-account authenticator
    script at every existing implicit account's address (SA-V1 item 9 /
    C2b — code and storage live in [Storage.Authenticator], no KT1
    indirection). Mirrors [Liquidity_baking_migration.init] in spirit:
    walks the contract index, derives seed keys for each implicit
    account from the legacy [Manager] storage, and writes the
    authenticator's [Code] and [Storage] to the
    [Storage.Authenticator] namespace via
    [Authenticator_origination.install_at_implicit].

    Idempotent against entries already populated by
    [Authenticator.apply_reveal] (e.g. an account that gets revealed
    inside the same activation step): if an authenticator is already
    installed, the walker leaves it alone. *)
val init :
  Raw_context.t ->
  (Raw_context.t * Migration_repr.origination_result list) tzresult Lwt.t
