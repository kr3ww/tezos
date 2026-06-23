(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2022 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

open Protocol
open Environment
open Error_monad
open Alpha_context

(* Slots returned by this function are assumed by consumers to be in increasing
   order, hence the use of [Slot.Range.rev_fold_es]. *)
let shards ctxt ~level =
  let open Lwt_result_syntax in
  let*? () = Dal.assert_feature_enabled ctxt in
  let number_of_shards = Constants.dal_number_of_shards ctxt in
  let*? slots = Slot.Range.create ~min:0 ~count:number_of_shards in
  Slot.Range.rev_fold_es
    (fun (ctxt, map) slot ->
      let*? round = Round.of_slot slot in
      let* ctxt, _, consensus_pk =
        Stake_distribution.baking_rights_owner ctxt level ~round
      in
      let slot = Slot.to_int slot in
      let map =
        Implicit_account_repr.Map.update
          consensus_pk.delegate
          (function None -> Some [slot] | Some slots -> Some (slot :: slots))
          map
      in
      return (ctxt, map))
    (ctxt, Implicit_account_repr.Map.empty)
    slots

(* Step 9-a — per-cycle line-topic assignment (ZODA DAL).

   Each delegate independently selects the [count] virtual line-topic indices
   with the smallest [blake2b (pkh ‖ index)], where
   [count = min (nb_topics, ceil (k * stake_fraction * nb_topics))].

   This "independent top-ceil ranking" gives: the exact [ceil] size (hence the
   small-baker floor: any delegate with positive stake gets >= 1 topic);
   maximal cross-cycle stability (a delegate's set depends only on its own pkh
   and size, so other delegates' stake changes never churn it); and a stateless,
   seed-free computation (unpredictability is not needed here — it lives in the
   per-level permutation of step 9-b). See
   dal-pq-notes/step-9a-topic-assignment.md. *)

(* Deterministic, well-distributed ranking value for [(pkh, index)]. *)
let topic_rank_key pkh index =
  Raw_hashes.blake2b
    (Data_encoding.Binary.to_bytes_exn
       Data_encoding.(tup2 Signature.Public_key_hash.encoding int31)
       (pkh, index))

(* Total order on ranked [(index, hash)] pairs: by hash, ties broken by index. *)
let compare_ranked (j1, h1) (j2, h2) =
  let c = Compare.Bytes.compare h1 h2 in
  if Compare.Int.(c <> 0) then c else Compare.Int.compare j1 j2

(* [topics_count ~nb_topics ~k ~total_stake_weight stake_weight] is
   [min (nb_topics, ceil (k * stake_weight * nb_topics / total_stake_weight))],
   computed over [Z] to avoid overflow. It is [>= 1] whenever
   [stake_weight > 0] (the small-baker floor) and [0] for null stake. *)
let topics_count ~nb_topics ~k ~total_stake_weight stake_weight =
  if
    Compare.Int64.(total_stake_weight <= 0L)
    || Compare.Int64.(stake_weight <= 0L)
  then 0
  else
    let num =
      Z.mul (Z.mul (Z.of_int k) (Z.of_int64 stake_weight)) (Z.of_int nb_topics)
    in
    let den = Z.of_int64 total_stake_weight in
    Compare.Int.min nb_topics (Z.to_int (Z.cdiv num den))

(* The [count] indices in [0, nb_topics) with the smallest rank key for [pkh],
   returned in increasing order. *)
let topics_of_delegate ~nb_topics ~count pkh =
  if Compare.Int.(count <= 0) then []
  else
    let rec build acc j =
      if Compare.Int.(j < 0) then acc
      else build ((j, topic_rank_key pkh j) :: acc) (j - 1)
    in
    build [] (nb_topics - 1)
    |> List.sort compare_ranked
    |> List.filteri (fun i _ -> Compare.Int.(i < count))
    |> List.map fst
    |> List.sort Compare.Int.compare

(* Pure core, unit-testable independently of the chain. *)
let assign_topics ~nb_topics ~k ~total_stake_weight delegates =
  List.map
    (fun (pkh, stake_weight) ->
      let count = topics_count ~nb_topics ~k ~total_stake_weight stake_weight in
      (pkh, topics_of_delegate ~nb_topics ~count pkh))
    delegates

let topic_assignment ctxt ~level =
  let open Lwt_result_syntax in
  let*? () = Dal.assert_feature_enabled ctxt in
  let nb_topics = Constants.dal_nb_topics ctxt in
  let k = Constants.dal_topic_coverage ctxt in
  let* ctxt, stake_info = Stake_distribution.stake_info ctxt level in
  let delegates =
    List.map
      (fun {Stake_distribution.consensus_pk; stake_weight} ->
        ( Implicit_account_repr.Forbidden.to_pkh consensus_pk.delegate,
          stake_weight ))
      stake_info.Stake_distribution.delegates
  in
  let assignment =
    assign_topics
      ~nb_topics
      ~k
      ~total_stake_weight:stake_info.Stake_distribution.total_stake_weight
      delegates
  in
  return (ctxt, assignment)
