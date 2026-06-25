(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Cryptobox = Tezos_crypto_zodal.Cryptobox
module Attestable_event = Tezos_zodal_node_services.Types.Attestable_event

(* Every index in [indices] of dimension [kind] is held in the store and passes
   the per-line proximity fold against the proof vectors (design §3). An empty
   [indices] yields [false]: a delegate accountable for no line of a dimension
   cannot vouch for it (callers handle "no assignment at all" separately). A
   missing line also yields [false] — the node only vouches for lines it both
   holds and has folded. *)
let dimension_attestable store cryptobox pc pv (slot_id : Store.slot_id) ~kind
    ~indices =
  let open Lwt_result_syntax in
  match indices with
  | [] -> return_false
  | _ ->
      let rec go = function
        | [] -> return_true
        | index :: rest -> (
            let* line = Store.find store slot_id ~kind ~index in
            match line with
            | None -> return_false
            | Some line ->
                if Cryptobox.verify_line_proximity cryptobox pc pv line then
                  go rest
                else return_false)
      in
      go indices

(* See [attestable.mli]. *)
let attestable_dimensions store cryptobox pc pv (slot_id : Store.slot_id)
    ~row_indices ~col_indices =
  let open Lwt_result_syntax in
  (* The slot-global cross-check binds [(u, u')]; if it fails the encoding is not
     a genuine tensor codeword, so neither dimension is vouched. *)
  if not (Cryptobox.verify_proof_vectors cryptobox pc pv) then
    return Attestable_event.{row = false; col = false}
  else
    let* row =
      dimension_attestable
        store
        cryptobox
        pc
        pv
        slot_id
        ~kind:Cryptobox.Row
        ~indices:row_indices
    in
    let* col =
      dimension_attestable
        store
        cryptobox
        pc
        pv
        slot_id
        ~kind:Cryptobox.Col
        ~indices:col_indices
    in
    return Attestable_event.{row; col}
