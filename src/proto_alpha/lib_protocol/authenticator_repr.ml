(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

type t = Single_pk of Signature.Public_key.t (* | Custom of code * storage *)

let pp fmt = function
  | Single_pk pk ->
      Format.fprintf fmt "[single public key: %a]" Signature.Public_key.pp pk

let encoding =
  let open Data_encoding in
  union
    [
      case
        (Tag 0)
        ~title:"single_pk"
        Signature.Public_key.encoding
        (function Single_pk pk -> Some pk)
        (fun pk -> Single_pk pk);
    ]

let to_bytes t = Data_encoding.Binary.to_bytes_exn encoding t

let hash t ~vanity = Saucisse_hash.hash_bytes [to_bytes t; vanity]
