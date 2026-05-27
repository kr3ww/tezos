(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

type 'a t = 'a Data_encoding.t

let string = Data_encoding.string

let int = Data_encoding.int31

let bool = Data_encoding.bool

let float = Data_encoding.float

let int32 = Data_encoding.int32

let int64 = Data_encoding.int64

let of_pp : (Format.formatter -> 'a -> unit) -> 'a t =
 fun pp ->
  Data_encoding.conv
    (Format.asprintf "%a" pp)
    (fun _ -> failwith "Encoding.of_pp: decoding not supported")
    Data_encoding.string

let pp encoding fmt x =
  Data_encoding.Json.pp fmt (Data_encoding.Json.construct encoding x)
