(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* 20 *)
let saucisse_hash = "\006\162\039" (* tzx(36) *)

module H =
  Blake2B.Make
    (Base58)
    (struct
      let name = "Saucisse_hash"

      let title = "A Programmable User Account ID"

      let b58check_prefix = saucisse_hash

      let size = Some 20
    end)

include H
include Path_encoding.Make_hex (H)

let () = Base58.check_encoded_prefix b58check_encoding "tzx" 36
