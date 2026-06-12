(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Tezos Foundation <contact@tezos.foundation> *)
(*                                                                           *)
(*****************************************************************************)

(** Human-readable four-word names for Trezor devices.

    Names are derived deterministically from the device ID returned in the
    Trezor [Features] message, using the same adjective-animal-adjective-animal
    scheme as {!Ledger_names}. *)

type t = {c : string; t : string; h : string; d : string}

val pp : Format.formatter -> t -> unit

(** [identify_device device_id] returns a four-word name derived
    deterministically from [device_id].
    Example: ["calculating-meerkat-straight-beetle"] *)
val identify_device : string -> t
