(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

let pad_slot ~parameters ~padding slot =
  let open Result_syntax in
  let slot_size = parameters.Cryptobox.slot_size in
  let slot_length = String.length slot in
  if slot_length > slot_size then
    Error
      (`Fail
         (Format.sprintf
            "slot too large: expected at most %d bytes, got %d"
            slot_size
            slot_length))
  else if slot_length = slot_size then return (Bytes.of_string slot)
  else
    let padding = String.make (slot_size - slot_length) padding in
    return (Bytes.of_string (slot ^ padding))

let encode ~parameters ~padding slot =
  let open Result_syntax in
  let* slot_bytes = pad_slot ~parameters ~padding slot in
  let* cryptobox = Cryptobox.make parameters in
  match Cryptobox.encode cryptobox slot_bytes with
  | Ok res -> Ok res
  | Error (`Fail s | `Slot_wrong_size s) -> Error (`Fail s)

let produce_publication_commitment ~parameters ~padding slot =
  let open Result_syntax in
  (* Only the on-chain publication commitment is kept; the encoding handle and
     proof vectors (needed for dissemination) are produced by {!encode}. *)
  let* _encoding, publication_commitment, _proof_vectors =
    encode ~parameters ~padding slot
  in
  return publication_commitment
