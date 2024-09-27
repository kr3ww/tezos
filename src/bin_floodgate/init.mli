(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Functori <contact@functori.com>              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** [init endpoint index] airdrops many accounts from the bootstrap
    ones and returns the airdropped accounts. The index is used to
    allow running several instances of Floodgate in parallel without
    using the same accounts. *)
val init : Uri.t -> int -> Account.t list Tezos_base.TzPervasives.tzresult Lwt.t
