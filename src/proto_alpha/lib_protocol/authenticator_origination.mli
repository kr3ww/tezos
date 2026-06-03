(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(** Per-account authenticator install path. SA-V1 item 9 / C2b: state
    lives at the implicit account's address in [Storage.Authenticator],
    no KT1 indirection. *)

(** [install_at_implicit ctxt source ~keys] writes the authenticator's
    [code] ([(constant "<KEY_RING_V1_HASH>")]) and initial [storage]
    [(source, keys)] to [Storage.Authenticator.{Code, Storage}] keyed
    by [source]. *)
val install_at_implicit :
  Raw_context.t ->
  Implicit_account_repr.t ->
  keys:(string * Signature.Public_key.t) list ->
  Raw_context.t tzresult Lwt.t

(** [is_installed ctxt source] returns [true] iff [source] has an
    authenticator entry at the implicit-address namespace. Single
    [mem] check on [Storage.Authenticator.Code]. *)
val is_installed :
  Raw_context.t -> Implicit_account_repr.t -> bool tzresult Lwt.t
