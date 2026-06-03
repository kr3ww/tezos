(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

type t = Signature.Public_key.t

let encoding = Signature.Public_key.encoding

let hash pk = Implicit_hash.of_pkh (Signature.Public_key.hash pk)

let is_bls = function
  | (Signature.Bls _ : Signature.public_key) -> true
  | _ -> false
