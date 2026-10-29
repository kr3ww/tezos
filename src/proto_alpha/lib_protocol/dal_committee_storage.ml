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
   bucket size.

   Two assumptions are load-bearing and only hold at the default [B = 1]:
   - the same [number_of_topics] is used as the threshold denominator for {e
     both} dimensions, which is correct only because the ZODA square is square
     ([number_of_rows = number_of_columns]; enforced by the rate-1/2 backend).
     If a rectangular geometry is ever enabled, the column dimension needs
     [number_of_columns / lines_per_topic] instead;
   - the integer division truncates when [lines_per_topic] does not divide
     [number_of_rows], orphaning the top [number_of_rows mod lines_per_topic]
     lines (covered by no topic). Both are moot at [B = 1].
   FIXME #3389: validate divisibility (and the square assumption) in
   [Constants_repr] before enabling bucketing or a rectangular geometry. *)
let number_of_topics ctxt =
  let open Result_syntax in
  let* ctxt, cryptobox = Raw_context.Dal.make_zodal ctxt in
  let number_of_rows = Dal_zodal.number_of_rows cryptobox in
  let lines_per_topic = Constants_storage.dal_lines_per_topic ctxt in
  return (ctxt, number_of_rows / Compare.Int.max 1 lines_per_topic)

(* Per-cycle topic assignment (step 9-a, Option B): each delegate's virtual
   topic indices for the cycle of [level], read from the assignment stored by the
   stateful min-churn rebalance at the cycle boundary
   ({!Delegate_sampler.select_distribution_for_cycle}). Empty if none is stored
   (DAL disabled, a cycle predating the feature, or the migration in-flight
   window). *)
let topic_assignment ctxt ~level =
  let open Lwt_result_syntax in
  let* stored =
    Storage.Dal_committee_assignment.find ctxt level.Level_repr.cycle
  in
  let assignment =
    Option.value ~default:[] stored
    |> List.map (fun (delegate, topics) ->
           (* FIXME-PA *)
           (Implicit_account_repr.Forbidden.to_pkh delegate, topics))
  in
  return (ctxt, assignment)

(* Per-slot line assignment (step 9-b): the per-cycle topic set mapped through the
   per-slot permutation derived from the slot's commitment. [level] is the
   publication level (where the slot is looked up); the topic set [T_A] is read at
   the slot's committee level (see the [Some] branch). Empty if no slot is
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
      (* [T_A] is the committee's per-cycle assignment, and the committee that
         attests a slot published at [level] is the one at the committee level
         [published_level + attestation_lag - 1] (see {!Zodal_slot_repr.Header}).
         Near a cycle boundary that committee level lies in a different cycle than
         the publication level, so [T_A] is read there — matching the
         per-dimension attestation accounting (step 10), which keys coverage on
         the committee level, and the node's committee-level verdict alignment. *)
      let attestation_lag = Constants_storage.dal_attestation_lag ctxt in
      let committee_level =
        Level_storage.from_raw
          ctxt
          (Raw_level_repr.add level.Level_repr.level (attestation_lag - 1))
      in
      let* ctxt, topics = topic_assignment ctxt ~level:committee_level in
      let assignment =
        List.map
          (fun (pkh, topics) ->
            (pkh, List.map perm topics |> List.sort Compare.Int.compare))
          topics
      in
      return (ctxt, assignment)

(* Per-delegate line count per dimension (HLP step 10): the delegate's stored
   per-cycle topic count times the bucket size [lines_per_topic]. The per-slot
   permutation is a bijection, so the count is the same for every slot and for
   both dimensions — hence read once per cycle from the stored assignment,
   mirroring the KZG [Baking.delegate_to_shard_count]. *)
let delegate_to_line_count ctxt ~level =
  let open Lwt_result_syntax in
  let lines_per_topic = Constants_storage.dal_lines_per_topic ctxt in
  let* stored =
    Storage.Dal_committee_assignment.find ctxt level.Level_repr.cycle
  in
  let map =
    List.fold_left
      (fun acc (delegate, topics) ->
        let count = List.length topics in
        if Compare.Int.(count > 0) then
          Implicit_account_repr.Map.add delegate (count * lines_per_topic) acc
        else acc)
      Implicit_account_repr.Map.empty
      (Option.value ~default:[] stored)
  in
  return (ctxt, map)
