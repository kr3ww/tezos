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
  (* TODO: remove when this is not a POC anymore *)
  assert (Compare.Int.(v > 0)) ;
  v

(* Invariants:
   - each shard index is assigned to at least one attester
   - each baker is assigned exactly [number_of_assigned_shards] shard indexes
   - the array is contiguous: if 0 <= i < length then assignment.(i) <> PKH.zero *)
(* TODO: the 2nd invariant is not satisfied as is: for instance a bker that
   should be assigned 2 shards may be assigned just 1 shard because it "extended
   indexes" [i] + [i + number_of_shards] are assigned to him. *)
type t = {
  (* TODO: mainly use a pkh to shard indexes map, and possibly store the array
     additionally (or lazily if possible) *)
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

let update t ~total_weight ~weights =
  let number_of_shards = t.number_of_shards in
  (* A. Build pkh to shard indexes map;
     iteration through the assigned shards: O(m) *)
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
     - initialize the array with (an upper bound on) the right length;
     - for each index, if it is assigned, copy the assignment, if it unassigned,
     give it to a receiver.
     Iteration O(n' + m) *)
  let capacity =
    (* TODO: This [max] is only here in order to be able to iterate in [assign]
       through all indexes [in] in old [t]. Maybe there's a better way. *)
    Compare.Int.max t.length (number_of_shards + List.length weights)
  in
  let new_assignment =
    FallbackArray.make capacity Signature.Public_key_hash.zero
  in
  (* This function iterates through all indexes up to [capacity] and assigns
     shard indexes when needed. It returns the remaining still unassigned
     indexes. *)
  let rec assign i unassigned_indexes receivers =
    if Compare.Int.(i < capacity) then (
      let in_unassigned = IntSet.mem i unassigned_indexes in
      let keep_assignment = Compare.Int.(i < t.length) && not in_unassigned in
      if keep_assignment then (
        let pkh = FallbackArray.get t.assignment i in
        assert (not @@ Signature.Public_key_hash.(equal pkh zero)) ;
        FallbackArray.set new_assignment i pkh ;
        assign (i + 1) unassigned_indexes receivers)
      else
        match Signature.Public_key_hash.Map.min_binding_opt receivers with
        | None ->
            (* no more receivers; we continue because there may be more indexes to be assigned *)
            if Compare.Int.(i < t.length) then
              assign (i + 1) unassigned_indexes receivers
            else
              (* we can stop, there will be no other index to be assigned *)
              unassigned_indexes
        | Some (pkh, _num_indexes) ->
            let unassigned_indexes =
              (* it can happen that this is a no-op, ie [in_unassigned = false];
                 that's not an issue *)
              IntSet.remove i unassigned_indexes
            in
            FallbackArray.set new_assignment i pkh ;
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
            assign (i + 1) unassigned_indexes receivers)
    else (
      (* TODO: remove this check when not a POC anymore *)
      assert (Signature.Public_key_hash.Map.is_empty receivers) ;
      unassigned_indexes)
  in
  let unassigned_indexes = assign 0 unassigned_indexes receivers in
  let num_unassigned = IntSet.cardinal unassigned_indexes in
  let length = total_to_assign in
  let new_assignment =
    if Compare.Int.(num_unassigned = 0) then new_assignment
    else
      (* The sequence of assigned indexes is not contiguous, some indexes may be
         un-assigned. We compact the array by shifting assigned indexes left. *)
      let compact_assignment =
        FallbackArray.make length Signature.Public_key_hash.zero
      in
      (* Fill the new array, skipping unassigned indexes. *)
      let j = ref 0 in
      for i = 0 to t.length - 1 do
        if not (IntSet.mem i unassigned_indexes) then (
          FallbackArray.set
            compact_assignment
            !j
            (FallbackArray.get new_assignment i) ;
          incr j)
      done ;
      compact_assignment
  in
  {t with assignment = new_assignment; length}
