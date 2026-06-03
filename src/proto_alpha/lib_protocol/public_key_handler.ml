(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

type t = Signature.Public_key.t

let encoding = Signature.Public_key.encoding

(* FIXME-PA: deriving the account id of a pkh-class account from its
   public key is this module's purpose, but the conversion should move
   behind a blessed [Account_hash] constructor rather than [Forbidden]. *)
let hash pk =
  Implicit_account_repr.Forbidden.of_pkh (Signature.Public_key.hash pk)

let is_bls = function
  | (Signature.Bls _ : Signature.public_key) -> true
  | _ -> false
