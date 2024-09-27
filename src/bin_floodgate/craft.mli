(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Functori <contact@functori.com>              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Craft a transaction from [from] to [to_] with amount [value]. The
    returned value is a signed transaction ready to be injected with
    [Rpc.send_transaction_batch]. *)
val craft :
  from:Account.t -> to_:Efunc.Private.address -> value:Z.t -> Efunc.Private.b
