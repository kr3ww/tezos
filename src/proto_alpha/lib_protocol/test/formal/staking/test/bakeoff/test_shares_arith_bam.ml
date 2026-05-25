(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Level A bake-off — bam / tezt-bam version.

    Same property as QCheck2 / Monolith / Crowbar bake-offs.  bam
    provides a gen combinator API plus shrinkers.  We use the
    library-mode driver for a fixed iteration count. *)

open Protocol

let pt_of_int n = Staking_pseudotoken_repr.of_z_exn (Z.of_int n)

let pt_to_int pt = Int64.to_int (Staking_pseudotoken_repr.to_int64 pt)

let ok_proto = function Ok v -> v | Error _ -> assert false

let model_mint delta sf ts =
  StakingModel.(
    Shares.to_int
      (do_mint (Mutez.of_int delta) (Mutez.of_int sf) (Shares.of_int ts)))

let proto_mint delta sf ts =
  if ts = 0 then delta
  else
    ok_proto
      (Staking_pseudotoken_repr.mul_ratio
         ~rounding:`Down
         (pt_of_int ts)
         ~num:(Int64.of_int delta)
         ~den:(Int64.of_int sf))
    |> pt_to_int

let iterations = 1_000_000

let divergences = ref 0

let buckets : (int, int) Stdlib.Hashtbl.t = Stdlib.Hashtbl.create 1024

let record_bucket sf ts =
  let k = if sf = 0 then -1 else 10 * ts / sf in
  let n = try Stdlib.Hashtbl.find buckets k with Not_found -> 0 in
  Stdlib.Hashtbl.replace buckets k (n + 1)

let gen =
  let open Bam.Std in
  let open Syntax in
  let* delta = int ~min:0 ~max:1_000_000 () in
  let* sf = int ~min:1 ~max:1_000_000 () in
  let* ts = int ~min:1 ~max:1_000_000 () in
  return (delta, sf, ts)

let test () =
  let start = Unix.gettimeofday () in
  (* bam's PRNG is PURE/immutable — running gen on the same state
     returns the same tree.  Re-seed each iteration so we sample
     across the input domain. *)
  for _ = 1 to iterations do
    let rng = Bam.Gen.Random.make_self_init () in
    let tree = Bam.Gen.run gen rng in
    let delta, sf, ts = Bam.Tree.root tree in
    record_bucket sf ts ;
    let m = model_mint delta sf ts in
    let p = proto_mint delta sf ts in
    if m <> p then incr divergences
  done ;
  let elapsed = Unix.gettimeofday () -. start in
  Printf.printf
    "{\"tool\":\"bam\",\"iter\":%d,\"time_s\":%.3f,\"iter_per_s\":%.0f,\"buckets\":%d,\"divergences\":%d}\n"
    iterations
    elapsed
    (float_of_int iterations /. elapsed)
    (Stdlib.Hashtbl.length buckets)
    !divergences

let () = test ()
