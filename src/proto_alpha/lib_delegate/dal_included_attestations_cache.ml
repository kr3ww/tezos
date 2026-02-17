(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

open Protocol
open Alpha_context
open Baking_state_types

module Level_map =
  Aches.Vache.Map (Aches.Vache.FIFO_Precise) (Aches.Vache.Strong)
    (struct
      include Int32

      let hash = Hashtbl.hash
    end)

module SlotSet = Set.Make (Int)

type attestation_info = {
  attested_level : int32;
      (** level at which the attestation was included on-chain. *)
  block_hash : Block_hash.t;
      (** hash of the block in which the attestation was included. *)
  slots : SlotSet.t;  (** set of slot indices attested by this delegate. *)
}

(* It records the earliest on-chain attestation seen for the given published level *)
type published_level_cache = attestation_info Level_map.t

type t = {
  cache : published_level_cache Delegate_id.Table.t;
  attestation_lags : int list;
  number_of_slots : int;
}

let create_delegate_table () = Delegate_id.Table.create 10

(** [get_or_create_delegate_cache t ~delegate_id] returns the level map for
    the given delegate, creating an empty one if needed. *)
let get_or_create_delegate_cache t ~delegate_id =
  match Delegate_id.Table.find_opt t.cache delegate_id with
  | Some level_map -> level_map
  | None ->
      let max_lag = List.fold_left max 0 t.attestation_lags in
      let level_map = Level_map.create (3 * max_lag) in
      Delegate_id.Table.replace t.cache delegate_id level_map ;
      level_map

let should_attest t ~delegate_id ~published_level ~slot_index ~head_level
    ~head_hash ~predecessor_hash =
  match Delegate_id.Table.find_opt t.cache delegate_id with
  | None ->
      Format.eprintf
        "1. GABRIEL_DEBUG: Attest = TRUE -> published_level: %ld, head_level: \
         %ld, predecessor_hash: %a, head_hash: %a@."
        published_level
        head_level
        Block_hash.pp
        predecessor_hash
        Block_hash.pp
        head_hash ;
      true
  | Some level_map -> (
      match Level_map.find_opt level_map published_level with
      | None ->
          Format.eprintf
            "2. GABRIEL_DEBUG: Attest = TRUE -> published_level: %ld, \
             head_level: %ld, predecessor_hash: %a, head_hash: %a@."
            published_level
            head_level
            Block_hash.pp
            predecessor_hash
            Block_hash.pp
            head_hash ;
          true
      | Some {attested_level; block_hash; slots} ->
          if not (SlotSet.mem slot_index slots) then (
            Format.eprintf
              "3. GABRIEL_DEBUG: Attest = TRUE -> published_level: %ld, \
               head_level: %ld, predecessor_hash: %a, head_hash: %a,  \
               attested_level: %ld, block_hash: %a@."
              published_level
              head_level
              Block_hash.pp
              predecessor_hash
              Block_hash.pp
              head_hash
              attested_level
              Block_hash.pp
              block_hash ;
            true)
          else
            let level_diff = Int32.sub head_level attested_level in
            if level_diff >= 2l then (
              (* Final by Tenderbake, don't re-attest *)
              Format.eprintf
                "4. GABRIEL_DEBUG: Attest = FALSE -> published_level: %ld, \
                 head_level: %ld, predecessor_hash: %a, head_hash: %a,  \
                 attested_level: %ld, block_hash: %a@."
                published_level
                head_level
                Block_hash.pp
                predecessor_hash
                Block_hash.pp
                head_hash
                attested_level
                Block_hash.pp
                block_hash ;
              false)
            else if
              (* re-organization possible; re-attest if we don't have the latest information *)
              level_diff = 0l
            then (
              (* possible 1-level reorg; that is, different round *)
              let mismatch = not (Block_hash.equal block_hash head_hash) in
              Format.eprintf
                "5. GABRIEL_DEBUG: Attest = %b -> published_level: %ld, \
                 head_level: %ld, predecessor_hash: %a, head_hash: %a,  \
                 attested_level: %ld, block_hash: %a@."
                mismatch
                published_level
                head_level
                Block_hash.pp
                predecessor_hash
                Block_hash.pp
                head_hash
                attested_level
                Block_hash.pp
                block_hash ;
              mismatch)
            else if level_diff = 1l then (
              (* possible 2-levels reorg *)
              let mismatch =
                not (Block_hash.equal block_hash predecessor_hash)
              in
              Format.eprintf
                "6. GABRIEL_DEBUG: Attest = %b -> published_level: %ld, \
                 head_level: %ld, predecessor_hash: %a, head_hash: %a,  \
                 attested_level: %ld, block_hash: %a@."
                mismatch
                published_level
                head_level
                Block_hash.pp
                predecessor_hash
                Block_hash.pp
                head_hash
                attested_level
                Block_hash.pp
                block_hash ;
              mismatch)
            else (* Unreachable *) assert false)

(** [extract_attested_pairs] returns one entry per [published_level] with the
    set of all slot indices that [attestations] marks as attested at that level.
    Entries for lag positions where no slots are attested are omitted. *)
let extract_attested_pairs ~attestation_lags ~number_of_slots ~number_of_lags
    ~attested_level attestations =
  List.filter_map
    (fun (lag_index, attestation_lag) ->
      let published_level =
        Int32.(sub attested_level (of_int attestation_lag))
      in
      let slots =
        List.fold_left
          (fun acc slot_index ->
            match Dal.Slot_index.of_int_opt ~number_of_slots slot_index with
            | None -> acc
            | Some slot_idx ->
                if
                  Dal.Attestations.is_attested
                    attestations
                    ~number_of_slots
                    ~number_of_lags
                    ~lag_index
                    slot_idx
                then SlotSet.add slot_index acc
                else acc)
          SlotSet.empty
          (Stdlib.List.init number_of_slots Fun.id)
      in
      if SlotSet.is_empty slots then None else Some (published_level, slots))
    (List.mapi (fun i lag -> (i, lag)) attestation_lags)

(** Extract DAL attestations from all consensus operations. *)
let extract_dal_attestations_from_operations ~attestation_lags ~number_of_slots
    ~attested_level operations =
  let number_of_lags = List.length attestation_lags in
  let acc = create_delegate_table () in
  let consensus_ops = List.nth operations 0 |> Option.value ~default:[] in
  Format.eprintf
    "GABRIEL_DEBUG: extract_dal - attested_level:%ld, consensus_ops count:%d@."
    attested_level
    (List.length consensus_ops) ;
  List.iter
    (fun (op : Protocol_client_context.Alpha_block_services.operation) ->
      match op.receipt with
      | Receipt
          (Operation_metadata {contents = Single_result receipt_result; _}) -> (
          match receipt_result with
          | Apply_results.Attestation_result {delegate; _} -> (
              match op.protocol_data with
              | Operation_data
                  {
                    contents =
                      Single
                        (Attestation
                           {
                             consensus_content = _;
                             dal_content = Some {attestations};
                           });
                    _;
                  } ->
                  let delegate_id = Delegate_id.of_pkh delegate in
                  let attested_pairs =
                    extract_attested_pairs
                      ~attestation_lags
                      ~number_of_slots
                      ~number_of_lags
                      ~attested_level
                      attestations
                  in
                  Delegate_id.Table.replace acc delegate_id attested_pairs
              | _ -> ())
          | Apply_results.Attestations_aggregate_result
              {committee = receipt_committee; _} -> (
              match op.protocol_data with
              | Operation_data
                  {
                    contents =
                      Single
                        (Attestations_aggregate
                           {consensus_content = _; committee = proto_committee});
                    _;
                  } ->
                  Stdlib.List.iter2
                    (fun (consensus_key, _power) (_slot, dal_content_opt) ->
                      Option.iter
                        (fun {attestations} ->
                          let delegate = consensus_key.Consensus_key.delegate in
                          let delegate_id = Delegate_id.of_pkh delegate in
                          let attested_pairs =
                            extract_attested_pairs
                              ~attestation_lags
                              ~number_of_slots
                              ~number_of_lags
                              ~attested_level
                              attestations
                          in
                          Delegate_id.Table.replace
                            acc
                            delegate_id
                            attested_pairs)
                        dal_content_opt)
                    receipt_committee
                    proto_committee
              | _ -> ())
          | _ -> ())
      | _ -> ())
    consensus_ops ;
  acc

let update_from_proposal t ~attested_level ~block_hash ~operations =
  Format.eprintf
    "0. GABRIEL_DEBUG: called update_from_proposal - attested_level : %ld@."
    attested_level ;
  let attestations =
    extract_dal_attestations_from_operations
      ~attestation_lags:t.attestation_lags
      ~number_of_slots:t.number_of_slots
      ~attested_level
      operations
  in
  Format.eprintf
    "0. GABRIEL_DEBUG: finished extract_dal_attestations_from_operations - \
     attested_level : %ld@."
    attested_level ;
  if Delegate_id.Table.length attestations = 0 then
    Format.eprintf
      "[GABRIEL_DEBUG]: empty attestations table for attested_level : %ld @."
      attested_level ;
  Delegate_id.Table.iter
    (fun delegate_id attested_pairs ->
      if List.is_empty attested_pairs then
        Format.eprintf
          "[GABRIEL_DEBUG]: empty attested_pairs for delegate : %a and \
           attested_level : %ld @."
          Delegate_id.pp
          delegate_id
          attested_level ;
      let delegate_cache = get_or_create_delegate_cache t ~delegate_id in
      List.iter
        (fun (published_level, slots) ->
          Format.eprintf
            "0. GABRIEL_DEBUG: called update_from_proposal - published_level : \
             %ld; attested_level : %ld@."
            published_level
            attested_level ;
          match Level_map.find_opt delegate_cache published_level with
          | None ->
              Format.eprintf
                "1. GABRIEL_DEBUG: update_from_proposal - published_level : \
                 %ld; attested_level : %ld@."
                published_level
                attested_level ;
              Level_map.replace
                delegate_cache
                published_level
                {attested_level; block_hash; slots}
          | Some existing ->
              (* Preserves the invariant that the cache keeps the earliest
                 on-chain attestation seen. This strict inequality can only
                 happen in case of a 2-level reorg. *)
              if attested_level <= existing.attested_level then
                Format.eprintf
                  "2. GABRIEL_DEBUG: update_from_proposal - published_level : \
                   %ld; attested_level : %ld@."
                  published_level
                  attested_level ;
              Level_map.replace
                delegate_cache
                published_level
                {attested_level; block_hash; slots})
        attested_pairs)
    attestations

let create ~attestation_lags ~number_of_slots =
  {cache = create_delegate_table (); attestation_lags; number_of_slots}
