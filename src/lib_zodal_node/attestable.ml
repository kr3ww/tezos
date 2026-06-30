(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Cryptobox = Tezos_crypto_zodal.Cryptobox
module Trap = Tezos_crypto_zodal.Trap
module Attestable_event = Tezos_zodal_node_services.Types.Attestable_event

let dimension_name = function Cryptobox.Row -> "row" | Cryptobox.Col -> "col"

(* Every index in [indices] of dimension [kind] is held in the store and passes
   the per-line proximity fold against the proof vectors (design §3). An empty
   [indices] yields [false]: a delegate accountable for no line of a dimension
   cannot vouch for it (callers handle "no assignment at all" separately). A
   missing or non-folding line also yields [false] — the node only vouches for
   lines it both holds and has folded.

   Traps (HLP step 11): when incentives are enabled [traps_fraction] is [Some f]
   and a held, folding line that is a trap for [pkh] also yields [false] — an
   honest baker holding a trap line in a dimension must not vouch for it. With
   [traps_fraction = None] (incentives disabled) no trap check runs. The check
   is per dimension and per line, so a trap on a row leaves the column verdict
   untouched. *)
let dimension_attestable store cryptobox pc pv (slot_id : Store.slot_id) ~kind
    ~indices ~pkh ~traps_fraction =
  let open Lwt_result_syntax in
  let line_is_trap line =
    match traps_fraction with
    | None -> return_false
    | Some traps_fraction -> (
        let trap_event event =
          Event.emit
            event
            ( slot_id.slot_index,
              slot_id.published_level,
              dimension_name kind,
              Cryptobox.line_index line,
              Signature.Public_key_hash.to_b58check pkh )
        in
        match Trap.line_is_trap pkh line ~traps_fraction with
        | Ok true ->
            let*! () = trap_event Event.cannot_attest_because_of_trap in
            return_true
        | Ok false -> return_false
        | Error _ ->
            (* Assume the worst: treat an unencodable line as a trap. *)
            let*! () = trap_event Event.trap_check_failure in
            return_true)
  in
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
                if not (Cryptobox.verify_line_proximity cryptobox pc pv line)
                then return_false
                else
                  let* is_trap = line_is_trap line in
                  if is_trap then return_false else go rest)
      in
      go indices

(* See [attestable.mli]. *)
let attestable_dimensions store cryptobox pc pv (slot_id : Store.slot_id)
    ~row_indices ~col_indices ~pkh ~traps_fraction =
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
        ~pkh
        ~traps_fraction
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
        ~pkh
        ~traps_fraction
    in
    return Attestable_event.{row; col}
