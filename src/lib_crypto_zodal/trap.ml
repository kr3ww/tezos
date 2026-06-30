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

(* The trap preimage binds the data [cells] to the line's position
   [(kind, index)]. This is REQUIRED, not cosmetic: distinct line indices
   routinely carry identical [cells] — every row of an all-zero slot, or the
   zero-padding rows of any non-full slot, since RS encoding maps zero to zero.
   Hashing [cells] alone would make those lines' trap draws perfectly
   correlated and collapse the per-line independence the trap-rate analysis
   relies on. Keeping [cells] in the preimage preserves the "unpredictable
   before download" property. Layout: [kind] (1 byte, Row=0/Col=1), [index]
   (4 bytes, little-endian int32), then [cells]. The protocol-side denunciation
   check must reproduce this exact layout. *)
let line_preimage line =
  let header = Bytes.create 5 in
  Bytes.set_uint8
    header
    0
    (match Cryptobox.line_kind line with Row -> 0 | Col -> 1) ;
  Bytes.set_int32_le header 1 (Int32.of_int (Cryptobox.line_index line)) ;
  Bytes.cat header (Cryptobox.line_cells line)

let line_is_trap pkh line ~traps_fraction =
  bytes_is_trap pkh (line_preimage line) ~traps_fraction
