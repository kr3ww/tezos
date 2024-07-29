(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

module Full : sig
  type t = {
    current_block_hash : Ethereum_types.block_hash;
    finalized_number : Ethereum_types.quantity;
    next_blueprint_number : Ethereum_types.quantity;
    evm_state : Evm_state.t;
    pending_upgrade : Ethereum_types.Upgrade.t option;
  }

  val get_waker : t ref Lwt.u

  val first_value : t -> unit

  val replace_with : t -> unit Lwt.t

  val get : unit -> t Lwt.t
end

module Minimal : sig
  type t = {next_blueprint_number : Ethereum_types.quantity}

  val get_waker : t ref Lwt.u

  val first_value : t -> unit

  val replace_with : t -> unit Lwt.t

  val get : unit -> t Lwt.t
end

module type NEXT_BLUEPRINT_NUMBER = sig
  val get : unit -> Ethereum_types.quantity Lwt.t
end

val next_blueprint_number_reader :
  [`Full | `Minimal] -> (module NEXT_BLUEPRINT_NUMBER)
