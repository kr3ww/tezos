(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Cryptobox = Tezos_crypto_zodal.Cryptobox
module Trap = Tezos_crypto_zodal.Trap
module Attestable_event = Tezos_zodal_node_services.Types.Attestable_event
module Index_set = Set.Make (Compare.Int)

(* [collect_verified store cryptobox pc pv slot_id ~kind ~candidates ~verified]
   returns [verified] augmented with every [candidates] index of dimension [kind]
   that is not already in it, is held in [store], and folds correctly against the
   proof vectors ([Cryptobox.verify_line_proximity], design §3). A line absent
   from the store or failing the fold is left out, to be retried when it
   (re-)arrives. The caller persists [verified] across arrivals, so each line is
   proximity-checked at most once — the costly primitive (the benchmark in
   [src/lib_crypto_zodal/test/test_cryptobox.ml] puts a line's proximity fold at
   ~100x its Merkle check and ~half a [verify_proof_vectors]). The slot-global
   [verify_proof_vectors] cross-check must have been established first: a line's
   proximity proof is only meaningful against valid [(u, u')]. *)
let collect_verified store cryptobox pc pv (slot_id : Store.slot_id) ~kind
    ~candidates ~verified =
  let open Lwt_result_syntax in
  List.fold_left_es
    (fun verified index ->
      if Index_set.mem index verified then return verified
      else
        let* line = Store.find store slot_id ~kind ~index in
        match line with
        | None -> return verified
        | Some line ->
            if Cryptobox.verify_line_proximity cryptobox pc pv line then
              return (Index_set.add index verified)
            else return verified)
    verified
    candidates

(* [dimension_vouched ~verified ~indices]: the node vouches a dimension iff it is
   accountable for at least one line of it ([indices] non-empty — a delegate
   accountable for no line cannot vouch) and every such line has passed proximity
   (is in [verified], from {!collect_verified}). Pure: a subset test, no crypto,
   so it is cheap to re-run per delegate on every arrival. *)
let dimension_vouched ~verified ~indices =
  match indices with
  | [] -> false
  | _ -> List.for_all (fun index -> Index_set.mem index verified) indices

(* [verify_arrived cryptobox pc pv ~candidates ~verified line] folds a single
   just-arrived [line] {e in hand}, the per-arrival counterpart of
   {!collect_verified}'s one-shot store scan. If [line]'s physical index is one of
   the [candidates] (a physical line some served delegate is accountable for) and
   not already in [verified], it is proximity-checked
   ([Cryptobox.verify_line_proximity], design §3) and, on success, added. A line
   of no interest (not a candidate) or already verified is returned unchanged, and
   the costly fold is skipped. As for {!collect_verified}, the slot-global
   [verify_proof_vectors] must have been established first. No [Store] read: this
   is what makes accumulating a slot's verdict cost O(1) per gossip arrival rather
   than re-scanning the whole candidate set against the store every time. *)
let verify_arrived cryptobox pc pv ~candidates ~verified line =
  let index = Cryptobox.line_index line in
  if Index_set.mem index verified || not (Index_set.mem index candidates) then
    verified
  else if Cryptobox.verify_line_proximity cryptobox pc pv line then
    Index_set.add index verified
  else verified

let dimension_name = function Cryptobox.Row -> "row" | Cryptobox.Col -> "col"

(* [dimension_has_trap store slot_id ~commitment ~kind ~indices ~pkh
   ~traps_fraction] is [true] iff some line of [indices] on dimension [kind],
   held in [store], is a trap for [pkh] (HLP step 11), the slot being committed
   by [commitment]. An honest baker holding a trap line must abstain
   from that dimension, so the caller downgrades an otherwise-vouched dimension to
   [false] when this holds. Only the (cheap) trap hash runs here — never the
   proximity fold — so it does not disturb {!collect_verified}'s fold accounting;
   it is consulted only once [dimension_vouched] already holds (every accountable
   line held and folded), so a missing line is treated as "no trap here". A line
   whose trap preimage cannot be built is assumed to be a trap (fail closed).
   Emits {!Event.trap_check} once per call (so the re-scan rate is observable —
   see {!Daemon.emit_attestable_event}), and {!Event.cannot_attest_because_of_trap}
   / {!Event.trap_check_failure} per offending line. *)
let dimension_has_trap store (slot_id : Store.slot_id) ~commitment ~kind
    ~indices ~pkh ~traps_fraction =
  let open Lwt_result_syntax in
  let*! () =
    Event.emit
      Event.trap_check
      ( slot_id.slot_index,
        slot_id.published_level,
        dimension_name kind,
        Signature.Public_key_hash.to_b58check pkh )
  in
  let line_is_trap line =
    let trap_event event =
      Event.emit
        event
        ( slot_id.slot_index,
          slot_id.published_level,
          dimension_name kind,
          Cryptobox.line_index line,
          Signature.Public_key_hash.to_b58check pkh )
    in
    match Trap.line_is_trap pkh ~commitment line ~traps_fraction with
    | Ok true ->
        let*! () = trap_event Event.cannot_attest_because_of_trap in
        return_true
    | Ok false -> return_false
    | Error _ ->
        (* Assume the worst: treat an unencodable line as a trap. *)
        let*! () = trap_event Event.trap_check_failure in
        return_true
  in
  let rec go = function
    | [] -> return_false
    | index :: rest -> (
        let* line = Store.find store slot_id ~kind ~index in
        match line with
        | None -> go rest
        | Some line ->
            let* is_trap = line_is_trap line in
            if is_trap then return_true else go rest)
  in
  go indices

module Internal_for_tests = struct
  (* See [attestable.mli]. A self-contained one-shot proximity test (a fresh,
     empty [verified] set). Test-only: the daemon instead accumulates [verified]
     across arrivals via {!collect_verified} / {!dimension_vouched} so each line
     folds at most once (option (a), see {!Daemon.run}'s [emit_attestable_event]).
     Kept as the regression anchor for those two primitives composed together. *)
  let attestable_dimensions store cryptobox pc pv (slot_id : Store.slot_id)
      ~row_indices ~col_indices =
    let open Lwt_result_syntax in
    (* The slot-global cross-check binds [(u, u')]; if it fails the encoding is
       not a genuine tensor codeword, so neither dimension is vouched. *)
    if not (Cryptobox.verify_proof_vectors cryptobox pc pv) then
      return Attestable_event.{row = false; col = false}
    else
      let* verified_rows =
        collect_verified
          store
          cryptobox
          pc
          pv
          slot_id
          ~kind:Cryptobox.Row
          ~candidates:row_indices
          ~verified:Index_set.empty
      in
      let* verified_cols =
        collect_verified
          store
          cryptobox
          pc
          pv
          slot_id
          ~kind:Cryptobox.Col
          ~candidates:col_indices
          ~verified:Index_set.empty
      in
      return
        Attestable_event.
          {
            row = dimension_vouched ~verified:verified_rows ~indices:row_indices;
            col = dimension_vouched ~verified:verified_cols ~indices:col_indices;
          }
end
