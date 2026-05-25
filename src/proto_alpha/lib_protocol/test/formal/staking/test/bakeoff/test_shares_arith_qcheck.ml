(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Level A bake-off — QCheck2 version.

    Property: extracted [StakingModel.do_mint] ≡ live
    [Staking_pseudotoken_repr.mul_ratio ~Down ts ~num:delta ~den:sf]
    over random (delta, sf, ts) with delta ≥ 0, sf > 0, ts > 0.

    Mechanized conformance lemma (SharesProtocol.v:mint_conforms) is at Qed,
    so divergences should be 0.  The bake-off measures:
    - throughput (iterations / 60 s)
    - domain-space coverage (distinct (sf, ts) ratio buckets)
    - counterexample shrinking (qualitative) *)

open Protocol

let iterations = 1_000_000

let pt_of_int n = Staking_pseudotoken_repr.of_z_exn (Z.of_int n)

let pt_to_int pt = Int64.to_int (Staking_pseudotoken_repr.to_int64 pt)

let ok_proto = function Ok v -> v | Error _ -> assert false

(* Domain-space probe: count distinct (sf, ts) ratio buckets reached. *)
let ratio_buckets : (int, int) Stdlib.Hashtbl.t = Stdlib.Hashtbl.create 1024

let bucket_of sf ts = if sf = 0 then -1 else 10 * ts / sf (* 0.1 granularity *)

let record_bucket sf ts =
  let k = bucket_of sf ts in
  let n = try Stdlib.Hashtbl.find ratio_buckets k with Not_found -> 0 in
  Stdlib.Hashtbl.replace ratio_buckets k (n + 1)

let divergences = ref 0

let prop (delta, sf, ts) =
  record_bucket sf ts ;
  let model_mint =
    StakingModel.(
      Shares.to_int
        (do_mint (Mutez.of_int delta) (Mutez.of_int sf) (Shares.of_int ts)))
  in
  let proto_mint =
    if ts = 0 then delta
    else
      ok_proto
        (Staking_pseudotoken_repr.mul_ratio
           ~rounding:`Down
           (pt_of_int ts)
           ~num:(Int64.of_int delta)
           ~den:(Int64.of_int sf))
      |> pt_to_int
  in
  if model_mint <> proto_mint then incr divergences ;
  model_mint = proto_mint

let gen =
  QCheck2.Gen.(
    triple
      (int_range 0 1_000_000)
      (int_range 1 1_000_000)
      (int_range 1 1_000_000))

let test =
  QCheck2.Test.make
    ~name:"qcheck_shares_arith_conformance"
    ~count:iterations
    gen
    prop

let () =
  let start = Unix.gettimeofday () in
  let _ = QCheck_base_runner.run_tests ~verbose:false [test] in
  let elapsed = Unix.gettimeofday () -. start in
  Printf.printf
    "{\"tool\":\"QCheck2\",\"iter\":%d,\"time_s\":%.3f,\"iter_per_s\":%.0f,\"buckets\":%d,\"divergences\":%d}\n"
    iterations
    elapsed
    (float_of_int iterations /. elapsed)
    (Stdlib.Hashtbl.length ratio_buckets)
    !divergences
