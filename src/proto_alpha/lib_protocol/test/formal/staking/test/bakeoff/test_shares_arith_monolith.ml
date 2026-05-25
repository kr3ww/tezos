(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Level A bake-off — Monolith version.

    Same property as QCheck2 bake-off, but driven by Monolith's
    spec-based fuzzer.  Supports AFL coverage guidance when invoked
    under `afl-fuzz`; in random mode (default) provides a throughput
    comparator.

    Reference = extracted model; Candidate = live proto_alpha. *)

open Monolith
open Protocol

let pt_of_int n = Staking_pseudotoken_repr.of_z_exn (Z.of_int n)

let pt_to_int pt = Int64.to_int (Staking_pseudotoken_repr.to_int64 pt)

let ok_proto = function Ok v -> v | Error _ -> assert false

module R = struct
  let mint delta sf ts =
    StakingModel.(
      Shares.to_int
        (do_mint (Mutez.of_int delta) (Mutez.of_int sf) (Shares.of_int ts)))
end

module C = struct
  let mint delta sf ts =
    if ts = 0 then delta
    else
      ok_proto
        (Staking_pseudotoken_repr.mul_ratio
           ~rounding:`Down
           (pt_of_int ts)
           ~num:(Int64.of_int delta)
           ~den:(Int64.of_int sf))
      |> pt_to_int
end

let tez_amount = lt 1_000_000

let shares_amount = lt 1_000_000

let nonzero x = x > 0

let () =
  let spec =
    tez_amount ^> (nonzero % tez_amount) ^> (nonzero % shares_amount) ^> int
  in
  declare "proto_mint_conformance" spec R.mint C.mint

let () =
  let fuel = 5 in
  main fuel
