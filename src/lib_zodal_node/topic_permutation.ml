(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

(* [blake2b] exactly as the protocol environment (see
   [src/lib_protocol_environment/environment_V16.ml]'s [Raw_hashes.blake2b]), so
   the node's [pi] is byte-identical to the protocol's
   [Dal_committee_repr.topic_permutation]. *)
let blake2b msg =
  Tezos_crypto.Blake2B.to_bytes (Tezos_crypto.Blake2B.hash_bytes [msg])

(* Deterministic ranking value for [commitment_bytes ‖ index], mirroring the
   protocol's [rank_key] (same [int31] index serialisation). *)
let rank_key prefix index =
  blake2b
    (Bytes.cat
       prefix
       (Data_encoding.Binary.to_bytes_exn Data_encoding.int31 index))

(* Total order on ranked [(index, hash)] pairs: by hash, ties broken by index —
   identical to the protocol's [compare_ranked]. *)
let compare_ranked (i1, h1) (i2, h2) =
  let c = Compare.Bytes.compare h1 h2 in
  if Compare.Int.(c <> 0) then c else Compare.Int.compare i1 i2

(* Memoise the permutation per commitment: [perm.(t) = pi(t)]. The node validates
   one [pi(t)] per received line, so without memoisation it would re-rank all
   indices on every message. *)
let memo : (bytes, int array) Stdlib.Hashtbl.t = Stdlib.Hashtbl.create 16

(* Cap on the number of memoised permutations — one entry per distinct published
   commitment, so without a bound the table would grow for the node's lifetime.
   When full it is cleared wholesale: rebuilding a permutation is cheap next to
   the attestation window, and the working set (the slots currently in flight) is
   far below the cap, so the common case stays a hit. *)
let memo_capacity = 256

let build prefix ~number_of_topics =
  (* [pi(i) = rank of i in the hash order] — its image is exactly
     [0, number_of_topics), so it is a bijection by construction. *)
  let rec ranked acc i =
    if Compare.Int.(i < 0) then acc
    else ranked ((i, rank_key prefix i) :: acc) (i - 1)
  in
  let order = List.sort compare_ranked (ranked [] (number_of_topics - 1)) in
  let perm = Array.make (Compare.Int.max number_of_topics 0) 0 in
  List.iteri (fun rank (i, _) -> perm.(i) <- rank) order ;
  perm

let permutation commitment ~number_of_topics =
  (* Seeded by the *whole* commitment [row_root ‖ col_root] (design.md §4:
     π = H(commitment)), byte-identical to the protocol's
     [Dal_committee_repr.topic_permutation]: same root order, same
     [Line_root.to_bytes], same [rank_key]. *)
  let prefix =
    Bytes.cat
      (Cryptobox.Line_root.to_bytes commitment.Cryptobox.row_root)
      (Cryptobox.Line_root.to_bytes commitment.Cryptobox.col_root)
  in
  let perm =
    match Stdlib.Hashtbl.find_opt memo prefix with
    | Some perm when Compare.Int.(Array.length perm = number_of_topics) -> perm
    | _ ->
        let perm = build prefix ~number_of_topics in
        if Compare.Int.(Stdlib.Hashtbl.length memo >= memo_capacity) then
          Stdlib.Hashtbl.reset memo ;
        Stdlib.Hashtbl.replace memo prefix perm ;
        perm
  in
  fun t -> if Compare.Int.(t >= 0 && t < number_of_topics) then perm.(t) else t
