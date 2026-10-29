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

(* The dummy slot is [header] followed by pseudorandom filler, Blake2B in counter
   mode seeded by [header], up to [slot_size]: not zero padding, so that dummy
   slots do not repeat lines from one level to the next. *)
let dummy_slot_content ~slot_size header =
  let header_length = String.length header in
  if header_length >= slot_size then header
  else
    let buf = Bytes.create slot_size in
    Bytes.blit_string header 0 buf 0 header_length ;
    let seed = Tezos_crypto.Blake2B.(hash_string [header] |> to_string) in
    let rec fill counter pos =
      if pos < slot_size then (
        let block =
          Tezos_crypto.Blake2B.(
            hash_string [seed; string_of_int counter] |> to_string)
        in
        let n = min (String.length block) (slot_size - pos) in
        Bytes.blit_string block 0 buf pos n ;
        fill (counter + 1) (pos + n))
    in
    fill 0 header_length ;
    Bytes.to_string buf
