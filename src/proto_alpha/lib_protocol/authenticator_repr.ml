(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

type t = Single_pk of Signature.Public_key.t (* | Custom of code * storage *)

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
