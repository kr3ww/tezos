(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Functori <contact@functori.com>              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Accounts from which transactions can be sent. *)

open Libsecp256k1.External

type t = private {mutable nonce : int; secret_key : Key.secret Key.t}

val increment_nonce : t -> unit

val from_string : string -> t
