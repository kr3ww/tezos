(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Functori <contact@functori.com>              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

open Libsecp256k1.External

type t = {mutable nonce : int; secret_key : Key.secret Key.t}

let increment_nonce account = account.nonce <- account.nonce + 1

let from_string (sk : string) =
  assert (String.sub sk 0 2 = "0x") ;
  {
    nonce = 0;
    secret_key =
      Libsecp256k1.External.Key.read_sk_exn (Efunc.Eth.Crypto.context ())
      @@ Hex.to_bigstring (`Hex (String.sub sk 2 (String.length sk - 2)));
  }
