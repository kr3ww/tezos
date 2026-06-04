(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(** Client-side derivation of SA-v2 counterfactual (tzx) accounts.

    A tzx address commits to the account's authentication policy:

      [tzx = Blake2b-20(KEY_RING_V2_HASH ‖ initial_storage_bytes ‖ salt)]

    where [initial_storage_bytes] is the canonical binary encoding of
    the v2 KeyRing storage in Optimized form. Everything here is pure:
    the template hash is embedded in the protocol library, so the
    address is computable before the account exists on-chain and
    without any node access. *)

open Protocol

(** The v2 KeyRing template's global-constants identifier
    ([Authenticator_template.key_ring_v2_hash]); the [code_ref] every
    SA-v2 [Init_account] names. *)
val code_ref : Script_expr_hash.t

(** [initial_storage_expr ~keys] is the v2 KeyRing initial storage for
    the [(name, pk)] entries of [keys], in Optimized form (keys as raw
    public-key bytes) — the only form [Init_account] accepts on the
    wire. *)
val initial_storage_expr :
  keys:(string * Signature.public_key) list -> Script_repr.expr

(** Canonical binary encoding of {!initial_storage_expr} — the exact
    bytes the address commits to. *)
val initial_storage_bytes : keys:(string * Signature.public_key) list -> bytes

(** [derive ~keys ~salt] is the counterfactual address committed by
    [(keys, salt)] under the v2 template. *)
val derive :
  keys:(string * Signature.public_key) list ->
  salt:bytes ->
  Implicit_account_repr.t
