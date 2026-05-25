(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Level A bake-off — Crowbar version.

    Same property as QCheck2 / Monolith bake-offs.  Crowbar supports
    AFL coverage guidance via its standalone binary.  In library mode
    (used here) it runs random mode with a fixed iteration count. *)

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

let gen_delta = Crowbar.map [Crowbar.range ~min:0 1_000_000] (fun x -> x)

let gen_nz = Crowbar.map [Crowbar.range ~min:1 1_000_000] (fun x -> x)

let () =
  Crowbar.add_test
    ~name:"crowbar_shares_arith_conformance"
    [gen_delta; gen_nz; gen_nz]
    (fun delta sf ts ->
      let m = model_mint delta sf ts in
      let p = proto_mint delta sf ts in
      Crowbar.check_eq ~pp:Format.pp_print_int ~cmp:compare ~eq:Int.equal m p)
