(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Context-level orchestration of the ZODA DAL committee assignment (step 9):
   derives [number_of_topics] from the cryptobox geometry, and composes the pure
   {!Dal_committee_repr} core with the cycle stake distribution and the published
   slot commitments. See dal-pq-notes/step-9{a,b}-*.md. *)

(* [number_of_topics = number_of_rows / lines_per_topic], where [number_of_rows]
   ([= m]) is the cryptobox square side and [lines_per_topic] ([= B]) is the
   bucket size. *)
let number_of_topics ctxt =
  let open Result_syntax in
  let* ctxt, cryptobox = Raw_context.Dal.make_zodal ctxt in
  let number_of_rows = Dal_zodal.number_of_rows cryptobox in
  let lines_per_topic = Constants_storage.dal_lines_per_topic ctxt in
  return (ctxt, number_of_rows / Compare.Int.max 1 lines_per_topic)

(* Per-cycle topic assignment (step 9-a): each delegate's virtual topic indices
   for the cycle of [level], from the cycle's stake distribution. *)
let topic_assignment ctxt ~level =
  let open Lwt_result_syntax in
  let*? ctxt, number_of_topics = number_of_topics ctxt in
  let k = Constants_storage.dal_topic_coverage ctxt in
  let* ctxt, stake_info = Delegate_sampler.stake_info ctxt level in
  let delegates =
    List.map
      (fun {Raw_context.consensus_pk; stake_weight} ->
        ( Implicit_account_repr.Forbidden.to_pkh
            consensus_pk.Raw_context.delegate,
          stake_weight ))
      stake_info.Raw_context.delegates
  in
  let assignment =
    Dal_committee_repr.assign_topics
      ~number_of_topics
      ~k
      ~total_stake_weight:stake_info.Raw_context.total_stake_weight
      delegates
  in
  return (ctxt, assignment)

(* Per-slot line assignment (step 9-b): the per-cycle topic set mapped through the
   per-slot permutation derived from the slot's commitment. Empty if no slot is
   published at [(level, slot_index)]. *)
let line_assignment ctxt ~level ~slot_index =
  let open Lwt_result_syntax in
  let*? ctxt, number_of_topics = number_of_topics ctxt in
  let* headers =
    Dal_slot_storage.find_slot_headers ctxt level.Level_repr.level
  in
  let commitment =
    Option.bind headers (fun headers ->
        List.find_map
          (fun ((h : Zodal_slot_repr.Header.t), _contract) ->
            if
              Compare.Int.equal
                (Dal_slot_index_repr.to_int h.id.index)
                slot_index
            then Some h.commitment
            else None)
          headers)
  in
  match commitment with
  | None -> return (ctxt, [])
  | Some commitment ->
      let perm =
        Dal_committee_repr.topic_permutation commitment ~number_of_topics
      in
      let* ctxt, topics = topic_assignment ctxt ~level in
      let assignment =
        List.map
          (fun (pkh, topics) ->
            (pkh, List.map perm topics |> List.sort Compare.Int.compare))
          topics
      in
      return (ctxt, assignment)
