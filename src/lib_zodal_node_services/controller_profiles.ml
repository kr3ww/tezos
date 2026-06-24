(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* The post-quantum (ZODA) DAL node's controller-profile model. This mirrors the
   KZG node's [Controller_profiles] (see [src/lib_dal_node_services]) so the
   alpha baker and the ZODA node share one self-contained profile contract,
   without the ZODA stack depending on the KZG services library. Until step 9-c
   the ZODA node ignores the registered profile (attestability is served
   node-globally), but the wire shape is kept so the baker bootstrap is
   unchanged. *)

module Slot_set = Set.Make (Int)
module Pkh_set = Signature.Public_key_hash.Set

type t = {operators : Slot_set.t; attesters : Pkh_set.t; observers : Slot_set.t}

let empty =
  {
    operators = Slot_set.empty;
    attesters = Pkh_set.empty;
    observers = Slot_set.empty;
  }

let has_operator {operators; _} = not (Slot_set.is_empty operators)

let has_attester {attesters; _} = not (Pkh_set.is_empty attesters)

let has_observer {observers; _} = not (Slot_set.is_empty observers)

let attester_only t =
  has_attester t && (not (has_operator t)) && not (has_observer t)

let attesters t = t.attesters

let is_empty t =
  (not (has_observer t)) && (not (has_attester t)) && not (has_operator t)

let operator_slot_out_of_bounds number_of_slots t =
  Slot_set.find_first (fun i -> i < 0 || i >= number_of_slots) t.operators

let observer_slot_out_of_bounds number_of_slots t =
  Slot_set.find_first (fun i -> i < 0 || i >= number_of_slots) t.observers

let is_observed_slot slot_index {observers; _} =
  Slot_set.mem slot_index observers

let is_operator_slot slot_index {operators; _} =
  Slot_set.mem slot_index operators

let can_publish_on_slot_index slot_index {observers; operators; _} =
  Slot_set.mem slot_index observers || Slot_set.mem slot_index operators

let get_all_slot_indexes {operators; observers; _} =
  Slot_set.(union operators observers |> to_seq) |> List.of_seq

let make ?(attesters = []) ?(operators = []) ?(observers = []) () =
  {
    operators = Slot_set.of_list operators;
    observers = Slot_set.of_list observers;
    attesters = Pkh_set.of_list attesters;
  }

let merge ?(on_new_attester = fun _ -> ()) t1 t2 =
  let ( @ ) = Slot_set.union in
  let ( @. ) =
    Pkh_set.iter
      (fun pkh ->
        if not (Pkh_set.mem pkh t1.attesters) then on_new_attester pkh)
      t2.attesters ;
    Pkh_set.union
  in
  {
    operators = t1.operators @ t2.operators;
    attesters = t1.attesters @. t2.attesters;
    observers = t1.observers @ t2.observers;
  }

let encoding =
  let open Data_encoding in
  conv
    (fun {operators; observers; attesters} ->
      ( Slot_set.elements operators,
        Slot_set.elements observers,
        Pkh_set.elements attesters ))
    (fun (operators, observers, attesters) ->
      {
        operators = Slot_set.of_list operators;
        observers = Slot_set.of_list observers;
        attesters = Pkh_set.of_list attesters;
      })
    (obj3
       (dft "operators" (list int31) [])
       (dft "observers" (list int31) [])
       (dft "attesters" (list Signature.Public_key_hash.encoding) []))
