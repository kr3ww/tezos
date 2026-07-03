(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** ZODA trap-denunciation accuser — candidate enumeration (HLP step 12, part
    5b). Sibling of [lib_dal_node/accuser.ml], but reshaped for ZODA's
    line-keyed topology.

    In the KZG node, topics are keyed by [pkh], so a trap is detected per
    (delegate, shard) at gossip time and stored in a per-delegate trap store; the
    accuser just reads it. Under ZODA, topics drop [pkh] (design §4): a received
    line carries no delegate and is held by ~k delegates, so there is no
    per-delegate trap store. The (delegate, trap line) association is instead
    reconstructed here, per block: for each delegate that DAL-attested a
    dimension, intersect its committee-assigned lines (the protocol's
    {!L1_tracker.get_line_assignment}) with the lines the node holds, and test
    each for trap-ness against that delegate.

    This module produces the injectable candidates; forging and injecting the
    entrapment evidence, the self-accusation guard, and wiring into the block
    loop are parts 5c/5d. *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox
module Trap = Tezos_crypto_zodal.Trap

(* An injectable trap denunciation: delegate [delegate] attested slot
   [slot_index] (at [lag_index], via the attestation [attestation_op] whose
   Tenderbake slot is [tb_slot]) while holding the trap [line] the node also
   holds. The line carries its Merkle path, so it is self-contained for the
   protocol's [verify_line] / [line_is_trap] re-checks (step 12 validation). *)
type candidate = {
  delegate : Signature.Public_key_hash.t;
  slot_index : int;
  line : Cryptobox.line;
  lag_index : int;
  tb_slot : int;
  attestation_op : Data_encoding.json;
}

(* The [(bitset dimension, line kind)] pairs, in a fixed order. The two are
   distinct types (the decoupled bitset reader vs. the cryptobox) that both mean
   rows/columns of [Z]. *)
let dimensions =
  [
    (Dal_attestation_bitset.Row, Cryptobox.Row);
    (Dal_attestation_bitset.Col, Cryptobox.Col);
  ]

(* The physical line indices assigned to [delegate] for this slot, from the
   committee line assignment (empty if the delegate holds none). *)
let assigned_indices line_assignment delegate =
  match
    List.find_opt
      (fun (a : L1_tracker.topic_assignment) ->
        Signature.Public_key_hash.equal a.delegate delegate)
      line_assignment
  with
  | Some {topics; _} -> topics
  | None -> []

(** [candidate_of_attester store ~slot_id ~lag_index ~number_of_slots
    ~number_of_lags ~traps_fraction ~line_assignment attester] returns
    [Some candidate] iff [attester]'s delegate vouched a dimension of
    [slot_id]'s slot while the node holds one of its assigned lines that is a
    trap for it. Returns the first such trap line (one denunciation per delegate
    and slot is enough). [None] if the delegate did not DAL-attest, holds no
    assigned trap line the node has, or its bitset is unparsable.

    A line whose trap preimage cannot be built is skipped (unlike the abstention
    path, which fails closed): a denunciation the protocol cannot re-check is
    rejected anyway, so injecting it would only be noise. *)
let candidate_of_attester store ~slot_id ~lag_index ~number_of_slots
    ~number_of_lags ~traps_fraction
    (line_assignment : L1_tracker.topic_assignment list)
    (attester : L1_tracker.dal_attester) =
  let open Lwt_result_syntax in
  match attester.dal_attestation with
  | None -> return None
  | Some bitset_str -> (
      match Dal_attestation_bitset.of_string bitset_str with
      | None -> return None
      | Some z ->
          let slot_index = slot_id.Store.slot_index in
          let indices = assigned_indices line_assignment attester.delegate in
          (* Dimensions the delegate vouched for this slot. *)
          let vouched_kinds =
            List.filter_map
              (fun (bit_dim, kind) ->
                if
                  Dal_attestation_bitset.is_attested
                    z
                    ~number_of_slots
                    ~number_of_lags
                    ~lag_index
                    ~dimension:bit_dim
                    slot_index
                then Some kind
                else None)
              dimensions
          in
          (* First held, assigned, trap line among the vouched dimensions. *)
          let rec scan_kinds = function
            | [] -> return None
            | kind :: other_kinds ->
                let rec scan_indices = function
                  | [] -> scan_kinds other_kinds
                  | index :: more -> (
                      let* line_opt = Store.find store slot_id ~kind ~index in
                      match line_opt with
                      | None -> scan_indices more
                      | Some line -> (
                          match
                            Trap.line_is_trap
                              attester.delegate
                              line
                              ~traps_fraction
                          with
                          | Ok true ->
                              return
                                (Some
                                   {
                                     delegate = attester.delegate;
                                     slot_index;
                                     line;
                                     lag_index;
                                     tb_slot = attester.tb_slot;
                                     attestation_op = attester.attestation_op;
                                   })
                          | Ok false | Error _ -> scan_indices more))
                in
                scan_indices indices
          in
          scan_kinds vouched_kinds)

(** [candidates store ~slot_id ~lag_index ~number_of_slots ~number_of_lags
    ~traps_fraction ~line_assignment ~attesters] runs
    {!candidate_of_attester} over every [attester] and returns the resulting
    denunciations. At most one per (delegate, slot). *)
let candidates store ~slot_id ~lag_index ~number_of_slots ~number_of_lags
    ~traps_fraction ~line_assignment ~attesters =
  let open Lwt_result_syntax in
  let* candidates =
    List.map_es
      (fun attester ->
        candidate_of_attester
          store
          ~slot_id
          ~lag_index
          ~number_of_slots
          ~number_of_lags
          ~traps_fraction
          line_assignment
          attester)
      attesters
  in
  return (List.filter_map Fun.id candidates)
