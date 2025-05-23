(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

type t

let to_bytes _t = assert false

let to_b58check _t = assert false

let to_short_b58check _t = assert false

let check ?watermark:_ _pk _signature _message = assert false
