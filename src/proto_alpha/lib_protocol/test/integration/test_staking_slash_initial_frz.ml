(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Protocol / Staking / Slashing
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/integration/main.exe \
                  -- --file test_staking_slash_initial_frz.ml
    Subject:      Documents the offset between stk_initial_frz in the Rocq
                  staking spec and initial_frozen_deposits in the protocol.

    The Rocq model records stk_initial_frz[m] at TickCycle(m→m+1), i.e. the
    frozen amount at the END of cycle m.

    The protocol records initial_frozen_deposits[m] inside
    select_new_distribution_at_cycle_end which is called during finalize_cycle
    at the end of cycle m − consensus_rights_delay − 1.  With
    consensus_rights_delay = 2 this is cycle m − 3 (three cycles earlier).

    Concretely for Denounce(cycle=6) in a test with test_constants (crd=2):
    ┌─────────────────┬────────────────────────────────────────────────────────┐
    │                 │ initial_frozen_deposits[6]                             │
    ├─────────────────┼────────────────────────────────────────────────────────┤
    │ Protocol        │ frozen at end of cycle 3 = 200_000_000_000 (genesis)  │
    │ Rocq model (v1) │ frozen at end of cycle 6 ≈ 20_559_039_641 (post ops)  │
    └─────────────────┴────────────────────────────────────────────────────────┘

    This leads to:
      protocol slash base = 5% × 200B  = 10_000_000_000 mutez
      model    slash base = 5% × 20.6B ≈  1_027_951_982 mutez

    Resulting proto_self_stake ≈ 10_500_724_734  vs  model ≈ 19_417_489_552.

    The spec fix is: in do_tick_cycle, record
      stk_initial_frz[stk_cycle + d − 1]   (d = 4 with test constants)
    instead of stk_initial_frz[stk_cycle].

    This test documents:
      (a) The exact protocol values at each step of the failing PBT scenario.
      (b) What initial_frozen_deposits[current_cycle] actually contains.
      (c) The computed slash and final self_stake.

    Two bakers are used: baker1 is the slashed delegate; baker2 is an
    unpunished delegate whose baking rights are used after baker1 is forbidden.
*)

open Protocol
open Alpha_context
open Lwt_result_syntax

(* =========================================================================
   Helpers
   ========================================================================= *)

let tez n = Tez.of_mutez_exn (Int64.of_int n)

(** Zero-issuance test constants — same as staking_machine.ml. *)
let test_constants =
  {
    Default_parameters.constants_test with
    issuance_weights =
      {
        Default_parameters.constants_test.issuance_weights with
        base_total_issued_per_minute = Tez.zero;
      };
    consensus_threshold_size = 0;
    origination_size = 0;
  }

let project_baker blk baker_pkh =
  let* own_opt =
    Context.Contract.staked_balance (B blk) (Contract.Implicit baker_pkh)
  in
  let own = Option.value own_opt ~default:Tez.zero in
  let* total = Context.Delegate.current_frozen_deposits (B blk) baker_pkh in
  let staked = Option.value (Tez.sub_opt total own) ~default:Tez.zero in
  let* shares = Context.Delegate.staking_denominator (B blk) baker_pkh in
  return
    ( Tez.to_mutez own |> Int64.to_int,
      Tez.to_mutez staked |> Int64.to_int,
      Z.to_int shares )

let log_state blk baker_pkh step_name =
  let* own, ext, shares = project_baker blk baker_pkh in
  Format.printf
    "  [%s] own=%d ext=%d shares=%d total=%d@."
    step_name
    own
    ext
    shares
    (own + ext) ;
  return_unit

(** Query initial_frozen_deposits for [baker_pkh] at the current cycle
    (= the stake distribution snapshot used for this cycle's misbehaviour
    base, i.e. the one taken crd+1 = 3 cycles earlier). *)
let get_initial_frozen blk baker_pkh =
  let* frozen = Context.Delegate.initial_frozen_deposits (B blk) baker_pkh in
  return (Tez.to_mutez frozen |> Int64.to_int)

(* =========================================================================
   The specific failing PBT scenario
   ========================================================================= *)

(** Reproduce the scenario that exposed the stk_initial_frz off-by-3.

    baker_self_stake = 200_000_000 (200 tez extra, on top of genesis 200K tez)
    staker_amount    = 100_000_000 (100 tez)

    Steps (derived from PBT counterexample after shrinking):
      1  SelfUnstake(33_970_397_718)
      2  ExternalUnstake(61_143_173)
      3  SelfStake(27_239_176)
      4  TickCycle                     → cycle 5
      5  SelfUnstake(141_160_206_084)
      6  SelfStake(361_621_994)
      7  ExternalUnstake(6_823_566)
      8  SelfUnstake(5_012_760_105)
      9  TickCycle                     → cycle 6
      10 ExternalStake(81_509_117)
      11 Denounce(6)                   — double-baking in cycle 6
      12 TickCycle (baker2 bakes)      → cycle 7
      13 TickCycle (baker2 bakes)      → cycle 8; slash applied

    Expected (model):
      stk_initial_frz[6] = 20_559_039_641  (frozen at END of cycle 6)
      slash_base          ≈ 1_027_951_982  (5% of 20.56B)
      stk_self_stake after ≈ 19_417_489_552

    Actual (protocol):
      initial_frozen_deposits[6] = 200_000_000_000  (frozen at end of cycle 3)
      slash_base                 = 10_000_000_000   (5% of 200B)
      stk_self_stake after       ≈ 10_500_724_734
*)
let test_slash_initial_frz_offset () =
  Format.printf "@.=== test_slash_initial_frz_offset ===@." ;
  (* 1. Setup — two bootstrap bakers (Ed25519).
     baker1 performs all staking operations and gets slashed.
     baker2 is unforbidden and can bake cycles 7-8 after baker1 is denounced. *)
  let* blk, bakers =
    Context.init_with_constants_n ~algo:Ed25519 test_constants 2
  in
  let baker1, baker2 =
    match bakers with
    | b1 :: b2 :: _ -> (b1, b2)
    | _ -> assert false
  in
  let* b1_acct = Context.Contract.manager (B blk) baker1 in
  let b1_pkh = b1_acct.pkh in
  let* b2_acct = Context.Contract.manager (B blk) baker2 in
  let b2_pkh = b2_acct.pkh in
  let baker_self_stake = 200_000_000 in
  let staker_amount = 100_000_000 in
  (* Fund staker. *)
  let staker_acct = Account.new_account () in
  let staker = Contract.Implicit staker_acct.pkh in
  let* fund_op =
    Op.transaction
      (B blk)
      ~fee:Tez.zero
      baker1
      staker
      (tez (staker_amount + 10_000_000_000))
  in
  let* blk = Block.bake ~operation:fund_op blk in
  Account.add_account staker_acct ;
  let* reveal_op = Op.revelation ~fee:Tez.zero (B blk) staker_acct.pk in
  let* blk = Block.bake ~operation:reveal_op blk in
  (* Set baker1 parameters: limit=5, edge=0. *)
  let delegate_params =
    Adaptive_issuance_helpers.
      {
        limit_of_staking_over_baking = Q.of_int 5;
        edge_of_baking_over_staking = Q.zero;
      }
  in
  let* set_p =
    Adaptive_issuance_helpers.set_delegate_parameters
      (B blk)
      baker1
      ~parameters:delegate_params
  in
  let* blk = Block.bake ~operation:set_p blk in
  (* Wait for parameter activation. *)
  let* blk =
    Block.bake_until_n_cycle_end
      (test_constants.delegate_parameters_activation_delay + 1)
      blk
  in
  (* Staker delegates to baker1. *)
  let* del_op =
    Op.delegation ~force_reveal:true (B blk) staker (Some b1_pkh)
  in
  let* blk = Block.bake ~operation:del_op blk in
  (* Baker1 self-stakes 200 tez extra. *)
  let* stake_baker =
    Op.transaction
      (B blk)
      ~entrypoint:Entrypoint.stake
      ~fee:Tez.zero
      baker1
      baker1
      (tez baker_self_stake)
  in
  let* blk = Block.bake ~operation:stake_baker blk in
  (* Staker stakes 100 tez. *)
  let* stake_staker =
    Op.transaction
      (B blk)
      ~entrypoint:Entrypoint.stake
      ~fee:Tez.zero
      staker
      staker
      (tez staker_amount)
  in
  let* blk = Block.bake ~operation:stake_staker blk in
  let cycle_init = Block.current_cycle blk |> Cycle.to_int32 |> Int32.to_int in
  Format.printf "  Initial cycle = %d (expected 4)@." cycle_init ;
  let* () = log_state blk b1_pkh "initial baker1" in

  let policy1 = Block.By_account b1_pkh in
  let policy2 = Block.By_account b2_pkh in
  let bake1 blk op = Block.bake ~policy:policy1 ~operation:op blk in

  (* Step 1: SelfUnstake(33_970_397_718). *)
  let* un1 =
    Op.transaction
      (B blk)
      ~entrypoint:Entrypoint.unstake
      ~fee:Tez.zero
      baker1
      baker1
      (tez 33_970_397_718)
  in
  let* blk = bake1 blk un1 in
  let* () = log_state blk b1_pkh "step1:self_unstake(33.97B)" in

  (* Step 2: ExternalUnstake(61_143_173). *)
  let* un2 =
    Op.transaction
      (B blk)
      ~entrypoint:Entrypoint.unstake
      ~fee:Tez.zero
      staker
      staker
      (tez 61_143_173)
  in
  let* blk = bake1 blk un2 in
  let* () = log_state blk b1_pkh "step2:ext_unstake(61M)" in

  (* Step 3: SelfStake(27_239_176). *)
  let* st3 =
    Op.transaction
      (B blk)
      ~entrypoint:Entrypoint.stake
      ~fee:Tez.zero
      baker1
      baker1
      (tez 27_239_176)
  in
  let* blk = bake1 blk st3 in
  let* () = log_state blk b1_pkh "step3:self_stake(27M)" in

  (* Step 4: TickCycle → cycle 5. *)
  let* blk = Block.bake_until_n_cycle_end ~policy:policy1 1 blk in
  let c5 = Block.current_cycle blk |> Cycle.to_int32 |> Int32.to_int in
  Format.printf "  After step4 TickCycle: cycle=%d (expected 5)@." c5 ;
  let* () = log_state blk b1_pkh "step4:tick→5" in

  (* Step 5: SelfUnstake(141_160_206_084). *)
  let* un5 =
    Op.transaction
      (B blk)
      ~entrypoint:Entrypoint.unstake
      ~fee:Tez.zero
      baker1
      baker1
      (tez 141_160_206_084)
  in
  let* blk = bake1 blk un5 in
  let* () = log_state blk b1_pkh "step5:self_unstake(141.2B)" in

  (* Step 6: SelfStake(361_621_994). *)
  let* st6 =
    Op.transaction
      (B blk)
      ~entrypoint:Entrypoint.stake
      ~fee:Tez.zero
      baker1
      baker1
      (tez 361_621_994)
  in
  let* blk = bake1 blk st6 in
  let* () = log_state blk b1_pkh "step6:self_stake(361M)" in

  (* Step 7: ExternalUnstake(6_823_566). *)
  let* un7 =
    Op.transaction
      (B blk)
      ~entrypoint:Entrypoint.unstake
      ~fee:Tez.zero
      staker
      staker
      (tez 6_823_566)
  in
  let* blk = bake1 blk un7 in
  let* () = log_state blk b1_pkh "step7:ext_unstake(6.8M)" in

  (* Step 8: SelfUnstake(5_012_760_105). *)
  let* un8 =
    Op.transaction
      (B blk)
      ~entrypoint:Entrypoint.unstake
      ~fee:Tez.zero
      baker1
      baker1
      (tez 5_012_760_105)
  in
  let* blk = bake1 blk un8 in
  let* () = log_state blk b1_pkh "step8:self_unstake(5.0B)" in

  (* Step 9: TickCycle → cycle 6.
     At start of cycle 6, finalize_cycle(4) runs and sets the stake
     distribution for cycle 4+1+crd=7.  Distribution for cycle 6 was set
     at start of cycle 4 (= genesis stakes, 200_000_000_000 mutez for baker1).
  *)
  let* blk = Block.bake_until_n_cycle_end ~policy:policy1 1 blk in
  let c6 = Block.current_cycle blk |> Cycle.to_int32 |> Int32.to_int in
  Format.printf "  After step9 TickCycle: cycle=%d (expected 6)@." c6 ;
  let* () = log_state blk b1_pkh "step9:tick→6" in

  (* Query initial_frozen_deposits[current_cycle=6] for baker1.
     This reads the stake distribution that was set at start of cycle 4
     (genesis), so it equals baker1's genesis frozen = 200_000_000_000 mutez. *)
  let* init_frz_c6 = get_initial_frozen blk b1_pkh in
  Format.printf
    "  initial_frozen_deposits[baker1, cycle=%d] = %d@."
    c6
    init_frz_c6 ;

  (* Step 10: ExternalStake(81_509_117). *)
  let* st10 =
    Op.transaction
      (B blk)
      ~entrypoint:Entrypoint.stake
      ~fee:Tez.zero
      staker
      staker
      (tez 81_509_117)
  in
  let* blk = bake1 blk st10 in
  let* () = log_state blk b1_pkh "step10:ext_stake(81M)" in

  (* Step 11: Denounce(6) — double-baking evidence.
     After this, baker1 is forbidden: it can no longer bake. *)
  let* tx_noop =
    Op.transaction
      (B blk)
      ~fee:Tez.zero
      baker1
      baker1
      (Tez.of_mutez_exn 1L)
  in
  let* fork_a = Block.bake ~policy:policy1 ~operation:tx_noop blk in
  let* fork_b = Block.bake ~policy:policy1 blk in
  let bh1, bh2 =
    let h1 = Block_header.hash fork_a.header
    and h2 = Block_header.hash fork_b.header in
    if Block_hash.compare h1 h2 < 0 then (fork_a.header, fork_b.header)
    else (fork_b.header, fork_a.header)
  in
  let denounce_op = Op.double_baking (B blk) bh1 bh2 in
  (* Baker2 includes the denounce evidence (baker1 is not yet forbidden at
     this point, but using baker2 avoids any ordering edge cases). *)
  let* blk = Block.bake ~policy:policy2 ~operation:denounce_op blk in
  let* () = log_state blk b1_pkh "step11:denounce(6) [baker2 bakes]" in

  (* Step 12: TickCycle → cycle 7.
     Baker1 is now forbidden.  Baker2 bakes the remaining blocks. *)
  let* blk = Block.bake_until_n_cycle_end ~policy:policy2 1 blk in
  let c7 = Block.current_cycle blk |> Cycle.to_int32 |> Int32.to_int in
  Format.printf "  After step12 TickCycle: cycle=%d (expected 7)@." c7 ;
  let* () = log_state blk b1_pkh "step12:tick→7 [baker2 bakes]" in

  (* Step 13: TickCycle → cycle 8.
     Protocol applies double-baking slash for cycle 6 during finalize_cycle(7)
     = first block of cycle 8.
     Slash base = initial_frozen_deposits[6] = 200_000_000_000 (genesis). *)
  let* blk = Block.bake_until_n_cycle_end ~policy:policy2 1 blk in
  let c8 = Block.current_cycle blk |> Cycle.to_int32 |> Int32.to_int in
  Format.printf "  After step13 TickCycle: cycle=%d (expected 8)@." c8 ;
  let* own_f, ext_f, _shares = project_baker blk b1_pkh in
  Format.printf
    "  FINAL baker1: own=%d ext=%d total=%d@."
    own_f
    ext_f
    (own_f + ext_f) ;

  let slash_5pct = init_frz_c6 * 5 / 100 in
  Format.printf
    "  init_frz[6]=%d  5%%=%d  model_own≈19_417_489_552  proto_own=%d  gap=%d@."
    init_frz_c6
    slash_5pct
    own_f
    (own_f - 19_417_489_552) ;

  (* Assertions:
     1. initial_frozen_deposits[6] for baker1 = genesis 200K tez.
        (The protocol uses the stake snapshot from 3 cycles earlier, not the
         end-of-cycle-6 snapshot that the Rocq model uses.)
     2. baker1's self_stake after slash ≈ 10_500_724_734.
        (Protocol slashes 5% of 200B = 10B, not 5% of 20.6B = 1B.) *)
  Alcotest.(check int)
    "initial_frozen_deposits[6] == genesis 200K tez (200_000_000_000)"
    200_000_000_000
    init_frz_c6 ;
  Alcotest.(check int)
    "proto self_stake after double-baking slash at cycle 8"
    10_500_724_734
    own_f ;
  return_unit

(* =========================================================================
   Registration
   ========================================================================= *)

let () =
  Tezt_helpers.register_test_es
    ~__FILE__
    ~title:
      "Staking slash: protocol initial_frozen_deposits is 3 cycles earlier \
       than model stk_initial_frz"
    ~additional_tags:["staking"; "slash"; "initial_frz"; "spec_bug"]
  @@ fun () -> test_slash_initial_frz_offset ()
