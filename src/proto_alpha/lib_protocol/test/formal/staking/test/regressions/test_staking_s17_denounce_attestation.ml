(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** S17 regression — Double-attestation denunciation, end-to-end lockstep.

    Component:  Protocol (staking) / formal conformance regression
    Reference:  UNCOVERED_EDGE_CASES.md §"Tier 5 — Issuance / reward
                edge corners" / "S17 — Denounce with `n = N` (max
                attester count for double-attestation)".  Tier-5 P3.
    Status:     GREEN expected.  On RED: likely (a)/(a') divergence on
                the [Double_attestation n] branch of [do_slash_pct] vs
                proto's [Slash_percentage.for_double_attestation] —
                file a Finding per CONFORMANCE_POLICY.md §Phase 2.

    What this scenario pins.  Spec's [do_slash_pct] [Double_attestation
    n] branch (`theories/ConsensusStakingSpec.v::do_slash_pct`):

      | Double_attestation n =>
          if Z.eqb T_thrs 0 then P
          else Z.min P ((n * n * P) / (T_thrs * T_thrs))

    against proto's [Slash_percentage.for_double_attestation]
    (`slash_percentage.ml:11-40`):

      if total_rights_denounced >= threshold_max then max_slashing
      else max_slashing × (rights / threshold)²

    where [T_thrs = N / 3] (spec) and [threshold_max ≈ N × numerator /
    denominator] (proto, default = 1/3 per `default_parameters.ml:395`,
    so [≈ N / 3] in practice).

    End-to-end coverage.  This regression invokes the full
    `Op.double_attestation` machinery: builds two competing attestations
    from baker_0 on conflicting forks, packages them as a
    `double_attestation_evidence` op, bakes a denunciation block
    containing the evidence, and verifies the spec applies the same
    slash percentage as proto when the next applicable
    [apply_one_pending] tick fires.

    Companion unit-style test.
    `test/test_staking_proto_conformance.ml::tc_p5_da_max_votes` pins
    the [n = N] formula endpoint directly (cap binds; both sides
    return [P]) without chain bake.  This regression complements that
    by exercising the path through the harness end-to-end at the
    empirical [n] (= baker_0's actual slot count at the
    misbehaviour level — set by the slot lottery, NOT [N]).

    Why not [n = N] end-to-end?  In our 7-baker bootstrap setup
    (bootstrap accounts × 7, equal stake), baker_0's expected slot
    count per level ≈ N / 7, not [N].  Reaching [n = N] would require
    either a single-baker fixture (incompatible with Finding-7i's
    quorum requirement after one denunciation) or a deliberately
    skewed stake distribution.  The boundary's correctness is
    instead pinned by the unit-style TC_P5-max test.

    Cycle arithmetic.  C_init = 4.  scenario fires
    [DenounceAttestation (4, n_actual)] where [n_actual] is computed
    inline by querying proto for baker_0's attesting power at
    [Block.current_level fork_a].  Subsequent TickCycle×r ticks the
    chain past the denunciation window so the slash applies via
    [apply_one_pending].  Lockstep ✓ at every step. *)

open Protocol
open Alpha_context
open Staking_machine

(** Drift tolerance retired (Finding 7m FULL CLOSURE, session 59,
    2026-05-06): spec's [Pct.t] now matches proto's [Percentage.t] at
    0.01% precision, and [do_slash_pct (Double_attestation n)] uses
    [ceil_div] (mirroring proto's [Percentage.mul_q_bounded ~round:`Up])
    bit-exactly.  The formerly bounded ≤ 1-unit-percent residual (=
    [slash_pct_da_bounded] envelope) collapses to equality
    ([SharesProtocol.slash_pct_da_conforms]).  S17 now asserts strict
    lockstep with no drift allowance. *)

(** Probe baker_0's actual attesting power at the next level (= the
    level that would be attested if we baked one block now).
    Returns it as an [int].  Used by the test to plumb the right
    [n] into the [DenounceAttestation] step. *)
let probe_baker0_attesting_power blk env : int tzresult Lwt.t =
  let open Lwt_result_syntax in
  let baker_policy = Block.By_account_with_minimal_round (env.baker_pkh, 0) in
  let need_att = env.test_constants.consensus_threshold_size > 0 in
  let* probe_blk =
    if need_att then bake_one_with_attestations baker_policy blk
    else Block.bake ~policy:baker_policy blk
  in
  let* n_int64 =
    Context.get_attesting_power_for_delegate (B probe_blk) env.baker_pkh
  in
  return (Int64.to_int n_int64)

let run_s17 () =
  let open Lwt_result_syntax in
  let specs = {baker_self_stake = 200_000_000; staker_amount = 100_000_000} in
  (* Use [test_constants_pdb100] (100 % double-baking slash, but Double_
     attestation uses its own formula so [p_db] is unused on this path).
     Zero issuance keeps reward arithmetic out of the way so the test
     pins the slash arithmetic in isolation. *)
  let* blk0, sigma0, env =
    build
      ~params:params_pdb100
      ~test_constants:test_constants_pdb100
      specs
  in
  (* Probe baker_0's attesting power at the next bake level — that's
     the [n_actual] proto will see.  The DenounceAttestation step
     verifies the test-author-specified [n] matches this. *)
  let* n_actual = probe_baker0_attesting_power blk0 env in
  if n_actual <= 0 then
    Stdlib.failwith
      (Format.asprintf
         "S17: baker_0 has 0 attesting power at level %ld — cannot construct \
          a double-attestation evidence.  Re-bake until baker_0 has slots \
          (slot lottery: 7 bakers × 67 slots = ~9.5 expected)."
         (Block.current_level blk0)) ;
  let cycle_now = Cycle.to_int32 (Block.current_cycle blk0) |> Int32.to_int in
  let scenario =
    [DenounceAttestation (cycle_now, n_actual); TickCycle; TickCycle]
  in
  let* _ = ValidationMachine.run env scenario (blk0, sigma0) in
  return ()

let extract_qcheck_tzresult p =
  match Lwt_main.run p with
  | Ok () -> true
  | Error err ->
      QCheck2.Test.fail_reportf
        "tzresult Error: %a"
        Error_monad.pp_print_trace
        err

let test_s17 =
  QCheck2.Test.make
    ~name:"staking_s17_denounce_attestation"
    ~count:1
    ~print:(fun () ->
      "S17 — Double-attestation denunciation, end-to-end lockstep on \
       slash_pct_da formula at empirical n")
    (QCheck2.Gen.return ())
    (fun () -> extract_qcheck_tzresult (run_s17 ()))

let () =
  Alcotest.run
    "staking-regressions"
    [("s17_denounce_attestation", [QCheck_alcotest.to_alcotest test_s17])]
