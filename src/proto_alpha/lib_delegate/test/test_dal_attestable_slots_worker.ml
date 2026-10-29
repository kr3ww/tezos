(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Baker, DAL attestable slots worker
    Invocation:   dune exec src/proto_alpha/lib_delegate/test/main.exe \
                   -- --file test_dal_attestable_slots_worker.ml
    Subject:      The worker folds the DAL node's per-dimension {row; col} verdict
                  into its cache. In particular a [Backfill] event carries the
                  verdict per slot and must be recorded verbatim — a slot the node
                  can vouch for in a single dimension must NOT be promoted to both
                  (ZODA, design §3).
*)

open Baking_state_types
module W = Dal_attestable_slots_worker
module T = Tezos_zodal_node_services.Types
module E = T.Attestable_event

let proto_tag = String.lowercase_ascii Protocol.name

let delegate_id =
  match
    Signature.Public_key_hash.of_b58check "tz1KqTpEZ7Yob7QbPE4Hy4Wo8fHG8LhKxZSx"
  with
  | Ok pkh -> Delegate_id.of_pkh pkh
  | Error _ -> assert false

let show_status = function
  | W.Attestable d -> Printf.sprintf "Attestable{row=%b;col=%b}" d.E.row d.E.col
  | W.Trap -> "Trap"
  | W.Unknown -> "Unknown"

(* A backfill replays the node's verdicts on (re)subscription. Each replayed slot
   carries its own {row; col} verdict, and the worker must record it as-is: a
   row-only (or column-only) slot stays single-dimension, never both. This guards
   against fabricating a dimension the node never vouched for (over-attestation). *)
let test_backfill_records_per_dimension () =
  let open Lwt_syntax in
  let number_of_slots = 8 in
  let state =
    W.create
      ~automaton_name:"test_backfill"
      ~attestation_lag:4
      ~attestation_lags:[1; 2; 3; 4]
      ~number_of_slots
  in
  let published_level = 100l in
  let slot slot_index = T.{published_level; slot_index} in
  let backfill_payload : E.backfill_payload =
    E.
      {
        attestable_slots =
          [
            (slot 1, {row = true; col = false});
            (slot 2, {row = false; col = true});
            (slot 5, {row = true; col = true});
          ];
        trap_slot_ids = [];
        no_assignment_committee_levels = [];
      }
  in
  W.Internal_for_tests.update_cache_backfill_payload
    state
    ~delegate_id
    ~backfill_payload ;
  let* statuses_opt =
    W.get_dal_attestable_slots state ~delegate_id ~published_level
  in
  match statuses_opt with
  | None ->
      Test.fail "expected a cache entry for the backfilled published level"
  | Some statuses ->
      let check_slot i expected =
        match List.nth_opt statuses i with
        | None -> Test.fail "no status for slot %d" i
        | Some st ->
            Check.((show_status st = expected) string)
              ~error_msg:(Printf.sprintf "slot %d: got %%L, expected %%R" i)
      in
      (* The single-dimension verdicts are recorded verbatim (the C4 guard). *)
      check_slot 1 "Attestable{row=true;col=false}" ;
      check_slot 2 "Attestable{row=false;col=true}" ;
      check_slot 5 "Attestable{row=true;col=true}" ;
      (* Untouched slots stay [Unknown] (no verdict observed). *)
      check_slot 0 "Unknown" ;
      check_slot 3 "Unknown" ;
      return_unit

let () =
  Test.register
    ~__FILE__
    ~title:
      (Protocol.name ^ ": DAL worker backfill records the per-dimension verdict")
    ~tags:[proto_tag; "baker"; "dal"; "attestable_slots_worker"; "backfill"]
    test_backfill_records_per_dimension
