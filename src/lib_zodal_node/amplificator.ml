(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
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

(* Outcome of {!reconstruct_entry}: the reconstructed prover handle, or a reason
   it could not be produced (kept event-free so both the amplifier and the RPC
   serving path — see [Rpc_server] — can report it in their own vocabulary). *)
type reconstruction =
  | Reconstructed of {entry : Slot_cache.entry; slot : Cryptobox.slot}
      (** The re-encoded prover handle [entry], and the decoded [slot] payload it
          was built from — the caller persists the latter in the compact
          {!Slot_payload_store} (steps 14-15) so it can re-encode the handle later
          without holding it in memory or re-reconstructing from lines. *)
  | Reconstruction_failed of string
      (** Not enough lines held to decode a dimension, or the re-encode failed. *)
  | Commitment_mismatch
      (** Reconstructed, but the re-encoded row-root differs from the on-chain
          commitment. Since every stored line Merkle-verified against the on-chain
          roots (step 8), this is a bug, not adversarial input. *)

(* Rebuild the slot's full prover [encoding] from the lines held in [store] for
   [(level, slot_index)] and re-encode it into a {!Slot_cache.entry}. Reads every
   held line of both dimensions; [reconstruct_from_lines] dispatches on whichever
   reaches its threshold. Runs the (in-process) FFI decode + encode. *)
let reconstruct_entry ~cryptobox ~store ~on_chain_commitment ~level ~slot_index
    =
  let open Lwt_result_syntax in
  let slot_id = Store.{published_level = level; slot_index} in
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
  match Cryptobox.reconstruct_from_lines cryptobox (rows @ cols) with
  | Error (`Not_enough_lines msg | `Fail msg) ->
      return (Reconstruction_failed msg)
  | Ok slot -> (
      match Cryptobox.encode cryptobox slot with
      | Error (`Slot_wrong_size msg | `Fail msg) ->
          return (Reconstruction_failed msg)
      | Ok (encoding, publication_commitment, proof_vectors) ->
          if
            not
              (Cryptobox.Commitment.equal
                 publication_commitment.Cryptobox.commitment
                 on_chain_commitment)
          then return Commitment_mismatch
          else
            return
              (Reconstructed
                 {
                   entry =
                     Slot_cache.
                       {
                         publication_commitment;
                         proof_vectors;
                         encoding;
                         slot_index;
                       };
                   slot;
                 }))

(* Reconstruct the square from the held lines and rebroadcast every line. Assumes
   the eligibility checks already passed. *)
let reconstruct_and_broadcast ~cryptobox ~store ~on_chain_commitment ~level
    ~slot_index ~dimension ~broadcast =
  let open Lwt_result_syntax in
  let*! () =
    Event.(emit amplification_started) (slot_index, level, dimension)
  in
  let* reconstruction =
    reconstruct_entry ~cryptobox ~store ~on_chain_commitment ~level ~slot_index
  in
  match reconstruction with
  | Reconstruction_failed msg ->
      let*! () = Event.(emit amplification_failed) (slot_index, level, msg) in
      return_unit
  | Commitment_mismatch ->
      (* The held lines all Merkle-verified against the on-chain roots (step 8),
         so a faithful reconstruction re-encodes to the same commitment; a
         mismatch means a bug, not adversarial input — abort rather than reseed
         the network with a divergent square. *)
      let*! () =
        Event.(emit amplification_commitment_mismatch) (slot_index, level)
      in
      return_unit
  | Reconstructed {entry; slot = _} ->
      let () = broadcast entry ~level in
      let lines = 2 * Cryptobox.number_of_rows cryptobox in
      let*! () = Event.(emit amplification_done) (slot_index, level, lines) in
      return_unit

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
