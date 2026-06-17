(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

let produce_publication_commitment ~parameters ~padding slot =
  let open Result_syntax in
  let slot_size = parameters.Cryptobox.slot_size in
  let slot_length = String.length slot in
  let* slot_bytes =
    if slot_length > slot_size then
      Error
        (`Fail
           (Format.sprintf
              "slot too large: expected at most %d bytes, got %d"
              slot_size
              slot_length))
    else if slot_length = slot_size then Ok (Bytes.of_string slot)
    else
      let padding = String.make (slot_size - slot_length) padding in
      Ok (Bytes.of_string (slot ^ padding))
  in
  let* cryptobox = Cryptobox.make parameters in
  (* The encoding handle and proof vectors feed dissemination (M3); for the
     publish path only the on-chain publication commitment is needed. *)
  let* _encoding, publication_commitment, _proof_vectors =
    match Cryptobox.encode cryptobox slot_bytes with
    | Ok res -> Ok res
    | Error (`Fail s | `Slot_wrong_size s) -> Error (`Fail s)
  in
  return publication_commitment
