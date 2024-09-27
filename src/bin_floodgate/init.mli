(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Functori <contact@functori.com>              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** [init endpoint] airdrops many accounts from the bootstrap ones and
    returns the airdropped accounts.  *)
val init : Uri.t -> Account.t list Tezos_base.TzPervasives.tzresult Lwt.t
