(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Concrete implementation of [Worker_tools.ENCODING] that uses
    [Data_encoding.t] as the encoding type. *)

type 'a t = 'a Data_encoding.t

val string : string t

val int : int t

val bool : bool t

val float : float t

val int32 : int32 t

val int64 : int64 t

val of_pp : (Format.formatter -> 'a -> unit) -> 'a t

val pp : 'a t -> Format.formatter -> 'a -> unit
