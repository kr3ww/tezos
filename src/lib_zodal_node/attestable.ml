(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

(* See [attestable.mli] for the two stubs (presence in place of the step-8
   proximity test; node-global hold in place of the step-9-c per-delegate
   assignment). *)
let attestable_dimensions store cryptobox (slot_id : Store.slot_id) =
  let open Lwt_result_syntax in
  let number_of_rows = Cryptobox.number_of_rows cryptobox in
  let number_of_columns = Cryptobox.number_of_columns cryptobox in
  let* held_rows = Store.count store slot_id ~kind:Cryptobox.Row in
  let* held_columns = Store.count store slot_id ~kind:Cryptobox.Col in
  let row = Compare.Int.equal held_rows number_of_rows in
  let col = Compare.Int.equal held_columns number_of_columns in
  return Tezos_zodal_node_services.Types.Attestable_event.{row; col}
