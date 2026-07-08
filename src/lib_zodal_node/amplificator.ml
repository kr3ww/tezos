(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                           *)
(*****************************************************************************)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

(* In-flight amplifications, keyed by (published_level, slot_index): the per-slot
   dedup lock. *)
type t = (int32 * int, unit) Stdlib.Hashtbl.t

let create () : t = Stdlib.Hashtbl.create 16

(* All lines of one [kind] held in the store for [slot_id], indices [0, bound). *)
let held_lines store slot_id ~kind ~bound =
  List.filter_map_es
    (fun index -> Store.find store slot_id ~kind ~index)
    (Stdlib.List.init bound Fun.id)

(* Reconstruct the square from the held lines and rebroadcast every line. Assumes
   the eligibility checks already passed; runs the (in-process) FFI decode. *)
let reconstruct_and_broadcast ~cryptobox ~store ~on_chain_commitment ~level
    ~slot_index ~dimension ~broadcast =
  let open Lwt_result_syntax in
  let slot_id = Store.{published_level = level; slot_index} in
  let*! () =
    Event.(emit amplification_started) (slot_index, level, dimension)
  in
  let* rows =
    held_lines
      store
      slot_id
      ~kind:Cryptobox.Row
      ~bound:(Cryptobox.number_of_rows cryptobox)
  in
  let* cols =
    held_lines
      store
      slot_id
      ~kind:Cryptobox.Col
      ~bound:(Cryptobox.number_of_columns cryptobox)
  in
  (* [reconstruct_from_lines] dispatches on whichever dimension reaches its
     threshold, so it is fine to hand it every held line of both dimensions. *)
  match Cryptobox.reconstruct_from_lines cryptobox (rows @ cols) with
  | Error (`Not_enough_lines msg | `Fail msg) ->
      let*! () = Event.(emit amplification_failed) (slot_index, level, msg) in
      return_unit
  | Ok slot -> (
      match Cryptobox.encode cryptobox slot with
      | Error (`Slot_wrong_size msg | `Fail msg) ->
          let*! () =
            Event.(emit amplification_failed) (slot_index, level, msg)
          in
          return_unit
      | Ok (encoding, publication_commitment, proof_vectors) ->
          (* The held lines all Merkle-verified against the on-chain roots
             (step 8), so a faithful reconstruction re-encodes to the same
             commitment; a mismatch means a bug, not adversarial input — abort
             rather than reseed the network with a divergent square. *)
          if
            not
              (Cryptobox.Commitment.equal
                 publication_commitment.Cryptobox.commitment
                 on_chain_commitment)
          then
            let*! () =
              Event.(emit amplification_commitment_mismatch) (slot_index, level)
            in
            return_unit
          else
            let entry =
              Slot_cache.
                {publication_commitment; proof_vectors; encoding; slot_index}
            in
            let () = broadcast entry ~level in
            let lines = 2 * Cryptobox.number_of_rows cryptobox in
            let*! () =
              Event.(emit amplification_done) (slot_index, level, lines)
            in
            return_unit)

let try_amplification t ~cryptobox ~store ~on_chain_commitment ~level
    ~slot_index ~delay_range ~broadcast () =
  let open Lwt_result_syntax in
  let slot_id = Store.{published_level = level; slot_index} in
  let key = (level, slot_index) in
  let n = Cryptobox.data_rows cryptobox in
  let n_prime = Cryptobox.data_columns cryptobox in
  let m = Cryptobox.number_of_rows cryptobox in
  let m_prime = Cryptobox.number_of_columns cryptobox in
  (* Eligibility, re-usable before and after the delay: a dimension can
     reconstruct, and the slot is not already whole. *)
  let status () =
    let* rows = Store.count store slot_id ~kind:Cryptobox.Row in
    let* cols = Store.count store slot_id ~kind:Cryptobox.Col in
    let can_reconstruct = rows >= n || cols >= n_prime in
    let complete = rows >= m && cols >= m_prime in
    let dimension = if rows >= n then "row" else "column" in
    return (can_reconstruct, complete, dimension)
  in
  let* can_reconstruct, complete, _dimension = status () in
  if (not can_reconstruct) || complete then return_unit
  else if Stdlib.Hashtbl.mem t key then
    (* An amplification for this slot is already in flight. *)
    return_unit
  else (
    Stdlib.Hashtbl.replace t key () ;
    let min_delay, max_delay = delay_range in
    let delay =
      min_delay +. Random.float (Float.max 0. (max_delay -. min_delay))
    in
    Lwt.dont_wait
      (fun () ->
        let open Lwt_syntax in
        let* () = Lwt_unix.sleep delay in
        (* Re-check after the delay: gossip may have completed the slot in the
           meantime, in which case there is nothing left to amplify. *)
        let* res =
          let open Lwt_result_syntax in
          let* _can, complete, dimension = status () in
          if complete then return_unit
          else
            reconstruct_and_broadcast
              ~cryptobox
              ~store
              ~on_chain_commitment
              ~level
              ~slot_index
              ~dimension
              ~broadcast
        in
        Stdlib.Hashtbl.remove t key ;
        match res with
        | Ok () -> return_unit
        | Error trace ->
            Event.(emit amplification_failed)
              (slot_index, level, Format.asprintf "%a" pp_print_trace trace))
      (fun _exn -> Stdlib.Hashtbl.remove t key) ;
    return_unit)
