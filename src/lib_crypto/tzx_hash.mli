(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(** Identifier of a counterfactual ([tzx]) implicit account (SA-v2).

    A 20-byte Blake2b digest — the same digest length as the tz1..tz5
    public key hashes — over the account's authentication-policy
    commitment [(template_hash ‖ initial_storage_bytes ‖ salt)], with
    b58check prefix [tzx(36)]. Unlike tz1..tz5, the preimage is an
    authenticator configuration rather than a single public key, so the
    address is computable off-chain before the account exists on-chain. *)

include S.HASH
