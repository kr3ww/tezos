(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Functori <contact@functori.com>              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Send a batches of transactions to the given endpoint. The length
    of each batch is at most [Constants.max_batch_length] *)
val send_transaction_batch :
  sends:Efunc.Private.b list ->
  endpoint:Uri.t ->
  unit Tezos_base.TzPervasives.tzresult Lwt.t
