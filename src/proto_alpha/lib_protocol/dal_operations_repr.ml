(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2022 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

module Publish_commitment = struct
  type t = {
    slot_index : Dal_slot_index_repr.t;
    publication_commitment : Zodal_slot_repr.Publication_commitment.t;
  }

  let encoding =
    let open Data_encoding in
    conv
      (fun {slot_index; publication_commitment} ->
        (slot_index, publication_commitment))
      (fun (slot_index, publication_commitment) ->
        {slot_index; publication_commitment})
      (obj2
         (req "slot_index" Dal_slot_index_repr.encoding)
         (req
            "publication_commitment"
            Zodal_slot_repr.Publication_commitment.encoding))

  let pp fmt {slot_index; publication_commitment} =
    Format.fprintf
      fmt
      "slot_index: %a, row_root: %a"
      Dal_slot_index_repr.pp
      slot_index
      Dal_zodal.Commitment.pp
      publication_commitment.Zodal_slot_repr.Publication_commitment.commitment

  (* The on-chain check is purely structural (design §1: no encoding proof at
     publish); the durable header keeps the row-root [commitment] and the
     [col_root] (needed for column-line trap denunciations), dropping the
     transient [proof_digest]. *)
  let slot_header ~cryptobox ~number_of_slots ~current_level
      ({slot_index; publication_commitment} : t) =
    let open Result_syntax in
    (* The durable commitment bundles both roots retained on-chain. *)
    let commitment =
      Zodal_slot_repr.Commitment.
        {
          row_root =
            publication_commitment
              .Zodal_slot_repr.Publication_commitment.commitment;
          col_root =
            publication_commitment
              .Zodal_slot_repr.Publication_commitment.col_root;
        }
    in
    let* max_slot_index =
      Dal_slot_index_repr.of_int ~number_of_slots (number_of_slots - 1)
    in
    let* () =
      error_unless
        Compare.Int.(
          Dal_slot_index_repr.compare slot_index max_slot_index <= 0
          && Dal_slot_index_repr.compare slot_index Dal_slot_index_repr.zero
             >= 0)
        (Dal_errors_repr.Dal_publish_commitment_invalid_index
           {given = slot_index; maximum = max_slot_index})
    in
    let* commitment_ok =
      Zodal_slot_repr.Header.verify_commitment cryptobox publication_commitment
    in
    let* () =
      error_unless
        commitment_ok
        (Dal_errors_repr.Dal_publish_commitment_invalid_proof {commitment})
    in
    return
      Zodal_slot_repr.Header.
        {id = {published_level = current_level; index = slot_index}; commitment}
end
