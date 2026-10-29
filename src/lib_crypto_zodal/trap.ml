(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* [bytes_is_trap pkh data ~traps_fraction] checks that
     `hash(pkh . data) <= traps_fraction * 2 ^ hash_size`,
   where the dot denotes concatenation and the hash is Blake2B.

   This mirrors {!Tezos_crypto_dal.Trap.share_is_trap} exactly (same hash, same
   threshold): the data ([line_cells] here, the share there) takes the place of
   the bytes hashed together with the public key hash. The two implementations
   must agree byte for byte with the protocol-side denunciation check — see
   trap.mli. *)
let bytes_is_trap =
  let hash_size_bits = 8 * Tezos_crypto.Blake2B.size in
  let two_to_hash_size = Z.(shift_left one hash_size_bits) in
  fun pkh data ~traps_fraction ->
    Result.map
      (fun pkh_bytes ->
        let hash =
          Tezos_crypto.Blake2B.(hash_bytes [pkh_bytes; data] |> to_string)
          |> Z.of_bits
        in
        let threshold =
          two_to_hash_size |> Q.of_bigint |> Q.mul traps_fraction |> Q.to_bigint
        in
        Z.leq hash threshold)
      (Data_encoding.Binary.to_bytes
         Tezos_crypto.Signature.Public_key_hash.encoding
         pkh)

(* The trap preimage binds the data [cells] to the slot [commitment] and to the
   line's position [(kind, index)]. Both are REQUIRED, not cosmetic: identical
   [cells] are routine — every row of an all-zero slot, or the zero-padding rows
   of any non-full slot, since RS encoding maps zero to zero — both at distinct
   positions of one slot and at the same position across slots. Without the
   position, those lines' trap draws within a slot would be perfectly
   correlated; without the commitment, a delegate drawing a trap on a padding
   line would hold that same trap in every slot (a permanent abstention), and
   could compute it before downloading anything. Keeping [cells] in the preimage
   preserves the "unpredictable before download" property. Layout: [row_root]
   then [col_root] (32 bytes each), [kind] (1 byte, Row=0/Col=1), [index]
   (4 bytes, little-endian int32), then [cells]. The protocol-side denunciation
   check must reproduce this exact layout. *)
let line_preimage ~(commitment : Cryptobox.commitment) line =
  let header = Bytes.create 5 in
  Bytes.set_uint8
    header
    0
    (match Cryptobox.line_kind line with Row -> 0 | Col -> 1) ;
  Bytes.set_int32_le header 1 (Int32.of_int (Cryptobox.line_index line)) ;
  Bytes.concat
    Bytes.empty
    [
      Cryptobox.Line_root.to_bytes commitment.row_root;
      Cryptobox.Line_root.to_bytes commitment.col_root;
      header;
      Cryptobox.line_cells line;
    ]

let line_is_trap pkh ~commitment line ~traps_fraction =
  bytes_is_trap pkh (line_preimage ~commitment line) ~traps_fraction
