(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

module Make (A : sig
  type t
end) =
struct
  let get, get_waker = Lwt.task ()

  let first_value v = Lwt.wakeup get_waker (ref v)

  let replace_with (new_val : A.t) =
    let open Lwt_syntax in
    let* head = get in
    head := new_val ;
    return_unit

  let get () =
    let open Lwt_syntax in
    let+ head = get in
    !head
end

module Full = struct
  type t = {
    current_block_hash : Ethereum_types.block_hash;
    finalized_number : Ethereum_types.quantity;
    next_blueprint_number : Ethereum_types.quantity;
    evm_state : Evm_state.t;
    pending_upgrade : Ethereum_types.Upgrade.t option;
  }

  include Make (struct
    type nonrec t = t
  end)
end

module Minimal = struct
  type t = {next_blueprint_number : Ethereum_types.quantity}

  include Make (struct
    type nonrec t = t
  end)
end

module type NEXT_BLUEPRINT_NUMBER = sig
  val get : unit -> Ethereum_types.quantity Lwt.t
end

let next_blueprint_number_reader = function
  | `Full ->
      (module struct
        open Full

        let get () =
          let open Lwt_syntax in
          let+ {next_blueprint_number; _} = get () in
          next_blueprint_number
      end : NEXT_BLUEPRINT_NUMBER)
  | `Minimal ->
      (module struct
        open Minimal

        let get () =
          let open Lwt_syntax in
          let+ {next_blueprint_number} = get () in
          next_blueprint_number
      end : NEXT_BLUEPRINT_NUMBER)
