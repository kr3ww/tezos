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

(** [install_v2_at_implicit ctxt source ~initial_storage] writes the
    SA-v2 authenticator state for a tzx account committed by an
    [Init_account]: [code] is [(constant "<KEY_RING_V2_HASH>")] and
    [storage] is [initial_storage], verbatim. Returns the number of
    bytes written, which the caller burns from the account. *)
val install_v2_at_implicit :
  Raw_context.t ->
  Implicit_account_repr.t ->
  initial_storage:Script_repr.lazy_expr ->
  (Raw_context.t * Z.t) tzresult Lwt.t

(** [is_installed ctxt source] returns [true] iff [source] has an
    authenticator entry at the implicit-address namespace. Single
    [mem] check on [Storage.Authenticator.Code]. *)
val is_installed :
  Raw_context.t -> Implicit_account_repr.t -> bool tzresult Lwt.t
