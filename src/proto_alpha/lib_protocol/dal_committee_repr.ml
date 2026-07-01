(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Pure core of the ZODA DAL committee assignment (step 9). Operates on the
   topic-index space [0, number_of_topics) and on commitments; no context. See
   dal-pq-notes/step-9a-topic-assignment.md and step-9b-line-assignment.md. *)

module Topic_map = Map.Make (Compare.Int)

(* Deterministic, well-distributed ranking value for [bytes ‖ index]. *)
let rank_key prefix index =
  Raw_hashes.blake2b
    (Bytes.cat
       prefix
       (Data_encoding.Binary.to_bytes_exn Data_encoding.int31 index))

(* Total order on ranked [(index, hash)] pairs: by hash, ties broken by index. *)
let compare_ranked (i1, h1) (i2, h2) =
  let c = Compare.Bytes.compare h1 h2 in
  if Compare.Int.(c <> 0) then c else Compare.Int.compare i1 i2

(* [topics_count ~number_of_topics ~k ~total_stake_weight stake_weight] is
   [min (number_of_topics, ceil (k * stake_weight * number_of_topics /
   total_stake_weight))], over [Z] to avoid overflow. It is [>= 1] whenever
   [stake_weight > 0] (the small-baker floor) and [0] for null stake. *)
let topics_count ~number_of_topics ~k ~total_stake_weight stake_weight =
  if
    Compare.Int64.(total_stake_weight <= 0L)
    || Compare.Int64.(stake_weight <= 0L)
  then 0
  else
    let num =
      Z.mul
        (Z.mul (Z.of_int k) (Z.of_int64 stake_weight))
        (Z.of_int number_of_topics)
    in
    let den = Z.of_int64 total_stake_weight in
    Compare.Int.min number_of_topics (Z.to_int (Z.cdiv num den))

(* The [count] topic indices in [0, number_of_topics) with the smallest rank key
   for [pkh], in increasing order. *)
let topics_of_delegate ~number_of_topics ~count pkh =
  if Compare.Int.(count <= 0) then []
  else
    let prefix =
      Data_encoding.Binary.to_bytes_exn Signature.Public_key_hash.encoding pkh
    in
    let rec build acc i =
      if Compare.Int.(i < 0) then acc
      else build ((i, rank_key prefix i) :: acc) (i - 1)
    in
    build [] (number_of_topics - 1)
    |> List.sort compare_ranked
    |> List.filteri (fun rank _ -> Compare.Int.(rank < count))
    |> List.map fst
    |> List.sort Compare.Int.compare

(* Per-cycle topic assignment (step 9-a). Each delegate independently selects the
   [ceil (k * stake_fraction * number_of_topics)] topic indices with the smallest
   [blake2b (pkh ‖ index)]: exact size (small-baker floor), maximal stability (a
   delegate's set depends only on its pkh and size), stateless. *)
let assign_topics ~number_of_topics ~k ~total_stake_weight delegates =
  List.map
    (fun (pkh, stake_weight) ->
      let count =
        topics_count ~number_of_topics ~k ~total_stake_weight stake_weight
      in
      (pkh, topics_of_delegate ~number_of_topics ~count pkh))
    delegates

(* Per-slot permutation [pi] of the topic-index space [0, number_of_topics)
   (step 9-b), as a function [topic index -> topic index]. Built by ranking topic
   indices by [blake2b (commitment ‖ index)] (the rank is the image), so it is a
   bijection by construction; redrawn per slot, so the sampled set is
   unpredictable until the slot is committed.

   At [lines_per_topic = 1] the topic index is the line index, so [pi] is the
   line permutation; with bucketing it permutes buckets and a separate expansion
   (not yet materialised) maps each to its lines.

   Known debt: [pi = H(commitment)] is grindable by the producer (it picks the
   commitment); closing this needs an L1 post-inclusion beacon (design.md §4). *)
let topic_permutation commitment ~number_of_topics =
  (* Seeded by the row-root only, matching the DAL node's permutation. *)
  let prefix =
    Dal_zodal.Commitment.to_bytes commitment.Zodal_slot_repr.Commitment.row_root
  in
  let rec topics acc i =
    if Compare.Int.(i < 0) then acc
    else topics ((i, rank_key prefix i) :: acc) (i - 1)
  in
  let order = List.sort compare_ranked (topics [] (number_of_topics - 1)) in
  let _, perm =
    List.fold_left
      (fun (rank, perm) (i, _) -> (rank + 1, Topic_map.add i rank perm))
      (0, Topic_map.empty)
      order
  in
  fun i -> Option.value (Topic_map.find_opt i perm) ~default:i
