(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

let number_of_assigned_shards ~number_of_shards ~total_weight ~weight =
  let open Int64 in
  let nominator = mul weight (of_int number_of_shards) in
  let f = div nominator total_weight in
  let v =
    to_int
    @@ if Compare.Int64.(rem nominator total_weight = 0L) then f else succ f
  in
  assert (Compare.Int.(v > 0)) ;
  v

(* Invariants:
   - each shard index is assigned to at least one attester
   - each baker is assigned exactly [number_of_assigned_shards] shard indexes
   - the array is contiguous: if 0 <= i < length then assignment.(i) <> PKH.zero *)
(* TODO: the 2nd invariant is not satisfied as is: for instance a baker that
   should be assigned 2 shards may be assigned just 1 shard because the
   "extended indexes" [i] and [i + number_of_shards] are assigned to him. Note
   that not just 1 shard can be lost in this way, there can be more such [i]
   assigned to him. *)
type t = {
  (* TODO: mainly use a pkh to shard indexes map,
     and possibly store the array additionally (or lazily if possible) *)
  assignment : Signature.public_key_hash FallbackArray.t;
  number_of_shards : int;
  length : int;
}

(* TODO: copied from sampler.ml *)
(* Note: this could go in the environment maybe? *)
let array_encoding : 'a Data_encoding.t -> 'a FallbackArray.t Data_encoding.t =
 fun venc ->
  let open Data_encoding in
  conv
    (fun array ->
      let length = FallbackArray.length array in
      let fallback = FallbackArray.fallback array in
      let elements =
        List.rev (FallbackArray.fold (fun acc elt -> elt :: acc) array [])
      in
      (length, fallback, elements))
    (fun (length, fallback, elements) ->
      let array = FallbackArray.make length fallback in
      List.iteri (fun i elt -> FallbackArray.set array i elt) elements ;
      array)
    (obj3
       (req "length" int31)
       (req "fallback" venc)
       (req "elements" (list venc)))

let encoding =
  let open Data_encoding in
  conv
    (fun {assignment; number_of_shards; length} ->
      (assignment, number_of_shards, length))
    (fun (assignment, number_of_shards, length) ->
      {assignment; number_of_shards; length})
    (obj3
       (req "assignment" (array_encoding Signature.Public_key_hash.encoding))
       (req "number_of_shards" int16)
       (req "length" int16))

let get t ~shard_index =
  let open Signature.Public_key_hash in
  let rec gather index acc =
    let pkh = FallbackArray.get t.assignment index in
    (* TODO: remove this assert when not in POC *)
    assert (not @@ equal pkh zero) ;
    let next_index = index + t.number_of_shards in
    let acc = Signature.Public_key_hash.Set.add pkh acc in
    if Compare.Int.(next_index < t.length) then gather next_index acc else acc
  in
  gather shard_index Signature.Public_key_hash.Set.empty

(* NOTE: similar to iteration A in [update]. TODO: unify? *)
let as_pkh_map t =
  let rec iter i map =
    if Compare.Int.(i >= t.number_of_shards) then map
    else
      let pkhs = get t ~shard_index:i in
      let map =
        Signature.Public_key_hash.Set.fold
          (fun pkh map ->
            Signature.Public_key_hash.Map.update
              pkh
              (function
                | None -> Some [i] | Some indexes -> Some (i :: indexes))
              map)
          pkhs
          map
      in
      iter (i + 1) map
  in
  iter 0 Signature.Public_key_hash.Map.empty

let init ~number_of_shards ~total_weight ~weights =
  let capacity = number_of_shards + List.length weights in
  let assignment = FallbackArray.make capacity Signature.Public_key_hash.zero in
  let num_assignments =
    List.fold_left
      (fun next_index (pkh, weight) ->
        let num_shards =
          number_of_assigned_shards ~total_weight ~weight ~number_of_shards
        in
        for i = next_index to next_index + num_shards - 1 do
          FallbackArray.set assignment i pkh
        done ;
        next_index + num_shards)
      0
      weights
  in
  assert (Compare.Int.(num_assignments <= capacity)) ;
  {assignment; number_of_shards; length = num_assignments}

module IntSet = Set.Make (Compare.Int)

(* TODO: using Seq.take (or maybe Seq.drop) would be faster! *)
let take_n_largest n s =
  let rec aux acc count set =
    if Compare.Int.(count = n) then acc
    else
      match IntSet.max_elt set with
      | None -> acc
      | Some max_elt ->
          aux (IntSet.add max_elt acc) (count + 1) (IntSet.remove max_elt set)
  in
  aux IntSet.empty 0 s

let get_assigned_indexes_map t =
  let _num_assigned_indexes, assigned_indexes_map =
    FallbackArray.fold
      (fun (i, map) pkh ->
        if Compare.Int.(i < t.length) then
          let new_map =
            Signature.Public_key_hash.Map.update
              pkh
              (function
                | None -> Some (IntSet.singleton i)
                | Some set -> Some (IntSet.add i set))
              map
          in
          (i + 1, new_map)
        else (i + 1, map))
      t.assignment
      (0, Signature.Public_key_hash.Map.empty)
  in
  assigned_indexes_map

let update t ~total_weight ~weights =
  let number_of_shards = t.number_of_shards in
  (* A. Build pkh to shard indexes map;
     iteration through the assigned shards: O(m) *)
  let assigned_indexes_map = get_assigned_indexes_map t in
  (* B. Build the [receivers] map from pkhs to numbers of indexes to be
     additionally assigned, and the set [unassigned_indexes] of unassigned
     indexes;
     iteration through the new weights: O(n') *)
  let receivers, new_committee, unassigned_indexes, total_to_assign =
    List.fold_left
      (fun (receivers, new_committee, unassigned_indexes, current_to_assign)
           (pkh, weight) ->
        let num_indexes_to_assign =
          number_of_assigned_shards ~total_weight ~weight ~number_of_shards
        in
        let receivers, unassigned_indexes =
          match Signature.Public_key_hash.Map.find pkh assigned_indexes_map with
          | None ->
              (* new baker *)
              ( Signature.Public_key_hash.Map.add
                  pkh
                  num_indexes_to_assign
                  receivers,
                unassigned_indexes )
          | Some assigned_indexes ->
              let num_indexes_assigned = IntSet.cardinal assigned_indexes in
              let delta = num_indexes_assigned - num_indexes_to_assign in
              if Compare.Int.(delta > 0) then
                let new_unassigned_indexes =
                  take_n_largest delta assigned_indexes
                in
                ( receivers,
                  IntSet.union unassigned_indexes new_unassigned_indexes )
              else if Compare.Int.(delta < 0) then
                ( Signature.Public_key_hash.Map.add pkh (-delta) receivers,
                  unassigned_indexes )
              else (receivers, unassigned_indexes)
        in
        ( receivers,
          Signature.Public_key_hash.Set.add pkh new_committee,
          unassigned_indexes,
          current_to_assign + num_indexes_to_assign ))
      ( Signature.Public_key_hash.Map.empty,
        Signature.Public_key_hash.Set.empty,
        IntSet.empty,
        0 )
      weights
  in

  (* C. Find the bakers who left the committee by going through the old committee
     and check whether they are in new committee;
     iteration through old bakers: O(n) *)
  let unassigned_indexes =
    Signature.Public_key_hash.Map.fold
      (fun pkh assigned_indexes unassigned_indexes ->
        match Signature.Public_key_hash.Set.find pkh new_committee with
        | None ->
            (* baker left; his indexes becomes unassigned *)
            IntSet.union unassigned_indexes assigned_indexes
        | Some _ ->
            (* in both old and new; dealt with in the previous iteration
               above *)
            unassigned_indexes)
      assigned_indexes_map
      unassigned_indexes
  in

  (* D. Given [receivers] and [unassigned_indexes], update [t]:
     - initialize the array with the right length;
     - for each index, if it is assigned, copy the assignment, if it unassigned,
     give it to a receiver.
     Iteration O(n' + m) *)
  let length = total_to_assign in
  let new_assignment =
    FallbackArray.make length Signature.Public_key_hash.zero
  in
  (* This function iterates through indexes in the old and new array and assigns
     shard indexes when needed. It returns the remaining still unassigned
     indexes. [index_in_old] is increased *)
  let rec assign ~index_in_new ~index_in_old unassigned_indexes receivers =
    if Compare.Int.(index_in_new >= length) then
      (* we have assigned all (new) indexes, we stop *)
      ()
    else
      let is_unassigned = IntSet.mem index_in_old unassigned_indexes in
      if (not is_unassigned) && Compare.Int.(index_in_old < t.length) then (
        let pkh = FallbackArray.get t.assignment index_in_old in
        assert (not @@ Signature.Public_key_hash.(equal pkh zero)) ;
        FallbackArray.set new_assignment index_in_new pkh ;
        let index_in_new = index_in_new + 1 in
        let index_in_old = index_in_old + 1 in
        assign ~index_in_new ~index_in_old unassigned_indexes receivers)
      else
        match Signature.Public_key_hash.Map.min_binding_opt receivers with
        | None ->
            (* no more receivers; we continue because there may be more assigned
               indexes whose assigned values need to be copied *)
            if Compare.Int.(index_in_old < t.length) then
              let index_in_old = index_in_old + 1 in
              assign ~index_in_new ~index_in_old unassigned_indexes receivers
            else
              (* we should have assigned all indexes, that is, index_in_new = length *)
              assert false
        | Some (pkh, _num_indexes) ->
            FallbackArray.set new_assignment index_in_new pkh ;
            let unassigned_indexes =
              if is_unassigned then
                IntSet.remove index_in_old unassigned_indexes
              else unassigned_indexes
            in
            let index_in_new = index_in_new + 1 in
            let index_in_old = index_in_old + 1 in
            let receivers =
              Signature.Public_key_hash.Map.update
                pkh
                (function
                  | None -> (* unreachable *) assert false
                  | Some num_indexes ->
                      assert (Compare.Int.(num_indexes > 0)) ;
                      if Compare.Int.(num_indexes = 1) then None
                      else Some (num_indexes - 1))
                receivers
            in
            assign ~index_in_old ~index_in_new unassigned_indexes receivers
  in
  let () =
    assign ~index_in_new:0 ~index_in_old:0 unassigned_indexes receivers
  in
  {t with assignment = new_assignment; length}

module Internal_for_tests = struct
  let get_assigned_indexes_map t =
    let map = get_assigned_indexes_map t in
    Signature.Public_key_hash.Map.map IntSet.elements map
end
