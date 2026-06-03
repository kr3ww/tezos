(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

open Protocol
open Alpha_context

(** Test helpers for inspecting an account's authenticator keyring.

    The authenticator's Michelson storage is [Pair owner (Seq entries)],
    where each entry is [Pair "name" pk]. The storage starts in Readable
    form ([String "name"], [String pk_b58]) immediately after the install
    at activation, then switches to Optimized form ([String "name"],
    [Bytes pk_bin]) the first time the Michelson interpreter re-unparses
    it through an admin entrypoint. Tests that string-match the
    serialised storage break across that transition; this helper returns
    the keyring as a typed list so callers compare {!Signature.Public_key.t}
    values directly. *)

(** [read_keyring ctxt contract] returns the [(name, pk)] entries
    enrolled in [contract]'s authenticator keyring.

    Order matches the Michelson storage layout: the [Seq] is iterated in
    its on-chain order, so [List.assoc] picks the first entry under a
    given name if duplicates exist.

    Fails with a test-grade [failwith] if:
    - [contract] is not an implicit account;
    - no authenticator is installed at the address;
    - the stored Michelson value cannot be decoded under either the
      Readable or the Optimized form expected by the v1 KeyRing template. *)
val read_keyring :
  Context.t ->
  Contract.t ->
  (string * Signature.Public_key.t) list tzresult Lwt.t
