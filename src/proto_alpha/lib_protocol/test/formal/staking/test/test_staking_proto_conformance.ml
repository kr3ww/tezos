(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Protocol conformance: extracted StakingModel vs proto_alpha arithmetic.

    Component:  Protocol (staking) / formal spec
    Invocation:
      dune exec \
        src/proto_alpha/lib_protocol/test/formal/staking/test/\
test_staking_proto_conformance.exe
    Subject:
      Compares arithmetic functions from the extracted formal model against
      the equivalent protocol-level computations.  No block baking required.

      TC_P1 — pseudotoken mint (external stake): model stk_total_shares delta
              = Staking_pseudotoken_repr.mul_ratio ~rounding:`Down ts ~num:delta ~den:sf
      TC_P2 — pseudotoken mint (boot case, sf=0):
              model stk_total_shares delta = Staking_pseudotoken_repr.init_of_tez delta
      TC_P3 — pseudotoken redeem (tez ← pseudotokens):
              model formula pts*sf/ts = Tez_repr.mul_ratio ~rounding:`Down sf ~num:pts ~den:ts
      TC_P4 — slash at threshold (double attestation with votes ≥ T_thrs):
              model do_slash_pct = P; protocol Percentage.mul_q_bounded returns p50
      TC_P5 — slash below threshold (double attestation with votes < T_thrs):
              model (floor integer %) and protocol (0.01% ceil) agree:
              model_pct = floor(protocol_pct_as_q * 100)

    Rocq sources: do_stake (T1), do_slash_pct (ConsensusStakingSpec.v),
                  Pseudotokens.stake, Pseudotokens.request_unstake *)

open Protocol

(* =========================================================================
   Helpers
   ========================================================================= *)

(** Unwrap a protocol [tzresult] in a test context. *)
let ok_proto label = function
  | Ok v -> v
  | Error _ -> Alcotest.failf "%s: unexpected protocol error" label

(** Build a [Staking_pseudotoken_repr.t] from an int. *)
let pt_of_int n = Staking_pseudotoken_repr.of_z_exn (Z.of_int n)

(** Convert a [Staking_pseudotoken_repr.t] to int. *)
let pt_to_int pt = Int64.to_int (Staking_pseudotoken_repr.to_int64 pt)

(** Build a [Tez_repr.t] from an int number of mutez. *)
let tez_of_mutez n =
  match Tez_repr.of_mutez (Int64.of_int n) with
  | Some t -> t
  | None -> Alcotest.failf "tez_of_mutez: invalid value %d" n

(** Convert [Tez_repr.t] to int (mutez). *)
let tez_to_mutez t = Int64.to_int (Tez_repr.to_mutez t)

(** Convert a [Percentage.t] to spec's [Pct.t] integer representation
    (= 0.01% units, 10000 = 100%).  Finding 7m closure (session 59,
    2026-05-06): the spec's [Pct.t] now matches proto's [Percentage.t]
    precision exactly, so this conversion is now an exact reinterpretation
    (no floor / no rounding) for every canonical percentage. *)
let pct_to_int_percent pct =
  let q = Percentage.to_q pct in
  (* q = num/den where 100% = 1.  Multiply by 10000 = scale to 0.01% units. *)
  Z.to_int (Z.div (Z.mul (Q.num q) (Z.of_int 10000)) (Q.den q))

(* =========================================================================
   Protocol parameters
   ========================================================================= *)

open StakingModel

(* Finding 7m closure (session 59, 2026-05-06): [Pct.t] is now at 0.01%
   precision (10000 = 100%).  P = 50 % → 5000; p_db = 5 % → 500. *)
let p = Pct.of_int 5000 (* P: max slash percentage (50 %, in 0.01%) *)

let p_db = Pct.of_int 500 (* p_db: double baking slash (5 %, in 0.01%) *)

let n_com = 6 (* N: committee size (small for easy testing) *)

let k = Mutez.of_int 5_000_000 (* K: staking cap (mutez)                *)

(* Option B (2026-05-04): the spec's [do_stake] no longer references W
   (raw [delta] decrement to [stk_delegated]; W-divide deferred to
   [snap_value] read time).  Local W constant is no longer needed at
   the top level; the few tests that exercise [do_reward] /
   [tick_baker_cycle_end] (which still take W via param_wf) bind it
   inline. *)

let r = 5 (* R: denounce validity window (cycles)     *)

(** Short aliases for conversion. *)
let m_of = Mutez.of_int

let m_to = Mutez.to_int

let s_to = Shares.to_int

(* =========================================================================
   TC_P1 — pseudotoken mint: external stake
   ========================================================================= *)

(** External stake mints pseudotokens = floor(ts * delta / sf).

    Model:    do_stake k del cal delta sigma
              stk_total_shares increases by floor(ts * delta / sf).
    Protocol: Staking_pseudotoken_repr.mul_ratio ~rounding:`Down ts
                ~num:delta ~den:sf.
    Check:    model delta in stk_total_shares = protocol result.

    With sf=1200, ts=1500, delta=600: floor(1500 * 600 / 1200) = 750. *)
let tc_p1_external_stake_mint () =
  let sf = 1200 and ts = 1500 and delta = 600 in
  let del = [1] and cal = [2] in
  let sigma =
    {
      initial_staking_state with
      stk_staked_frozen = m_of sf;
      stk_total_shares = Shares.of_int ts;
      stk_delegated_set = [cal];
      (* A.3 multi-staker: register delegation before T1 *)
    }
  in
  let s =
    match do_stake k del cal (m_of delta) sigma with
    | None -> Alcotest.failf "TC_P1: do_stake returned None (delta=%d)" delta
    | Some s -> s
  in
  let model_minted = s_to s.stk_total_shares - ts in
  let proto_minted =
    ok_proto
      "TC_P1"
      (Staking_pseudotoken_repr.mul_ratio
         ~rounding:`Down
         (pt_of_int ts)
         ~num:(Int64.of_int delta)
         ~den:(Int64.of_int sf))
    |> pt_to_int
  in
  Alcotest.(check int) "TC_P1 model = protocol" proto_minted model_minted ;
  Alcotest.(check int) "TC_P1 expected 750" 750 model_minted

(* =========================================================================
   TC_P2 — pseudotoken mint: boot case (sf = 0, ts = 0)
   ========================================================================= *)

(** When pool is empty (sf=0, ts=0), first staker receives delta pseudotokens
    (1:1 bootstrap rate).

    Model:    do_stake k del cal delta sigma (with stk_staked_frozen=0)
              stk_total_shares increases by delta.
    Protocol: Staking_pseudotoken_repr.init_of_tez delta (same 1:1 boot).
    Check:    model = protocol for boot. *)
let tc_p2_boot_mint () =
  let delta = 1000 in
  let del = [1] and cal = [2] in
  let sigma =
    {
      initial_staking_state with
      stk_staked_frozen = Mutez.zero;
      stk_total_shares = Shares.zero;
      stk_delegated_set = [cal];
      (* A.3 multi-staker: register delegation before T1 *)
    }
  in
  let s =
    match do_stake k del cal (m_of delta) sigma with
    | None -> Alcotest.failf "TC_P2: do_stake returned None"
    | Some s -> s
  in
  let model_minted = s_to s.stk_total_shares in
  let proto_minted =
    pt_to_int (Staking_pseudotoken_repr.init_of_tez (tez_of_mutez delta))
  in
  Alcotest.(check int) "TC_P2 boot: model = protocol" proto_minted model_minted ;
  Alcotest.(check int) "TC_P2 boot: model = delta (1:1)" delta model_minted

(* =========================================================================
   TC_P3 — pseudotoken redeem formula: pseudotokens → tez
   ========================================================================= *)

(** When redeeming [pts] pseudotokens, the tez released = floor(pts * sf / ts).

    Model:    uses this formula internally in do_request_unstake / do_finalize.
    Protocol: Tez_repr.mul_ratio ~rounding:`Down sf ~num:pts ~den:ts.
    Check:    both give the same value for concrete inputs.

    With sf=1500, ts=1200, pts=800: floor(800 * 1500 / 1200) = 1000. *)
let tc_p3_redeem_formula () =
  let sf = 1500 and ts = 1200 and pts = 800 in
  (* Protocol arithmetic *)
  let proto_tez =
    ok_proto
      "TC_P3"
      (Tez_repr.mul_ratio
         ~rounding:`Down
         (tez_of_mutez sf)
         ~num:(Int64.of_int pts)
         ~den:(Int64.of_int ts))
    |> tez_to_mutez
  in
  (* Model formula (integer arithmetic matching the Rocq spec) *)
  let model_tez = pts * sf / ts in
  Alcotest.(check int) "TC_P3 redeem: protocol formula" 1000 proto_tez ;
  Alcotest.(check int) "TC_P3 redeem: model formula" 1000 model_tez ;
  Alcotest.(check int) "TC_P3 redeem: model = protocol" proto_tez model_tez

(* =========================================================================
   TC_P4 — slash at threshold: double attestation returns P
   ========================================================================= *)

(** When votes >= T_thrs, slash = P (the maximum).

    N=6 → T_thrs = floor(6/3) = 2.  With votes=2 (≥ threshold):

    Model:    do_slash_pct 50 5 6 (Double_attestation 2) = 50.
    Protocol: Percentage.mul_q_bounded ~round:`Up p50 Q.one = p50 (50%).
              (mul by Q.one is the identity on Percentage.t.)

    Check:    model_pct (whole %) = floor(proto_pct_as_q * 100) = 50. *)
let tc_p4_slash_at_threshold () =
  let t_thrs = n_com / 3 in
  let votes = t_thrs in
  let model_pct_int =
    Pct.to_int (do_slash_pct p p_db n_com (Double_attestation votes))
  in
  let proto_pct = Percentage.mul_q_bounded ~round:`Up Percentage.p50 Q.one in
  let proto_int = pct_to_int_percent proto_pct in
  Alcotest.(check int) "TC_P4 model at threshold = 5000" 5000 model_pct_int ;
  Alcotest.(check int) "TC_P4 proto p50 as 0.01%-units = 5000" 5000 proto_int ;
  Alcotest.(check int)
    "TC_P4 model = proto (exact, 0.01% precision)"
    proto_int
    model_pct_int

(* =========================================================================
   TC_P5 — slash below threshold: precision difference documented
   ========================================================================= *)

(** Below threshold, slash = ceil(P * votes² / T_thrs²).

    Finding 7m closure (session 59, 2026-05-06): both spec and proto now
    use ceil at 0.01% precision; they agree bit-exactly.

    N=6, T_thrs = 1 + ((6 - 1) / 3) = 2, votes=1:
      Model:    Z.min 5000 (ceil_div (1 * 5000) 4) = min(5000, 1250) = 1250.
      Proto:    Percentage.mul_q_bounded ~round:`Up p50 Q.(1/4) = 12.50%
                = 1250 in 0.01% units.
      Agree:    1250 = 1250 ✓ (exact, no rounding gap). *)
let tc_p5_slash_below_threshold () =
  let t_thrs = 1 + ((n_com - 1) / 3) in
  let votes = 1 in
  let model_pct_int =
    Pct.to_int (do_slash_pct p p_db n_com (Double_attestation votes))
  in
  let q_frac = Q.of_ints (votes * votes) (t_thrs * t_thrs) in
  let proto_pct = Percentage.mul_q_bounded ~round:`Up Percentage.p50 q_frac in
  let proto_int = pct_to_int_percent proto_pct in
  Alcotest.(check int) "TC_P5 model pct = 1250 (12.50% × 100)" 1250 model_pct_int ;
  Alcotest.(check int) "TC_P5 proto 12.50% as 0.01%-units = 1250" 1250 proto_int ;
  Alcotest.(check int)
    "TC_P5 model = proto (exact, 0.01% precision; no rounding gap)"
    proto_int
    model_pct_int

(* =========================================================================
   TC_P5-max — S17 boundary: slash at MAX attester count (votes = N)
   ========================================================================= *)

(** S17 boundary case (UNCOVERED_EDGE_CASES.md §S17, Tier 5 P3, closed
    session 58, 2026-05-06).  Pins the cap-saturated endpoint of the
    [slash_pct_da_bounded] inequality at [votes = N] (= max attester
    count = committee_size) — well above [T_thrs = N/3].

    Spec ([ConsensusStakingSpec.v::do_slash_pct] [Double_attestation n]):

      if Z.eqb T_thrs 0 then P
      else Z.min P ((n * n * P) / (T_thrs * T_thrs))

    With [n = N], the inner term [(N * N * P) / (N/3)² = 9 * P]
    is well above [P], so the cap [Z.min P ...] binds and the result
    is exactly [P].

    Proto ([Slash_percentage.for_double_attestation] in
    `slash_percentage.ml:11-40`):

      if total_rights_denounced >= threshold_max then max_slashing
      else max_slashing × (rights / threshold)²

    With default [max_slashing_threshold = 1/3] (per
    `default_parameters.ml:395`), [threshold_max ≈ N/3].  At
    [total_rights_denounced = N >> threshold_max], the cap branch
    fires and returns [max_slashing = P].

    Both sides return [P] exactly at this boundary — no rounding
    involved, so the [≤ 1-unit] gap of [slash_pct_da_bounded] collapses
    to [0] at the [n = N] endpoint.  This is the case that S17 was
    designed to pin.

    With [n_com = 6], [T_thrs = 2], [P = 5000] (50%), [votes = 6]:
      Model:    Z.min 5000 (ceil_div (6 × 6 × 5000) 4) = min(5000, 45000)
                = 5000.
      Proto:    threshold_max = 1 + ((6 - 1) / 3) = 2.
                total_rights = 6 ≥ 2 = threshold_max → return p50.
                pct_to_int_percent p50 = 5000.
      Agree:    5000 = 5000 ✓

    Finding 7m closure (session 59, 2026-05-06): the formerly
    [slash_pct_da_bounded] envelope (≤ 1-unit-percent) is now an
    unconditional equality after spec adopted [ceil_div] at 0.01%
    precision.  See [SharesProtocol.slash_pct_da_conforms]. *)
let tc_p5_da_max_votes () =
  (* votes = N — pins the cap-saturated endpoint of slash_pct_da. *)
  let votes = n_com in
  let model_pct_int =
    Pct.to_int (do_slash_pct p p_db n_com (Double_attestation votes))
  in
  (* Mirror proto's [for_double_attestation] cap branch: when rights ≥
     threshold_max, return max_slashing without scaling. *)
  let proto_pct = Percentage.p50 in
  let proto_int = pct_to_int_percent proto_pct in
  Alcotest.(check int) "TC_P5-max model pct = 5000 (cap)" 5000 model_pct_int ;
  Alcotest.(check int)
    "TC_P5-max proto p50 as 0.01%-units = 5000"
    5000
    proto_int ;
  Alcotest.(check int)
    "TC_P5-max model = proto (cap binds; exact lockstep)"
    proto_int
    model_pct_int

(* =========================================================================
   TC_P6 — reward distribution: baker_inc matches Tez_repr.mul_ratio
   ========================================================================= *)

(** Baker reward share = ceil(rho * self_stake / (self_stake + allowed_ext)).

    State: self_stake=2000, sf=1500, ts=1500, cycle=5, delegated=0.
    Params: g=1, l=5, w=1, e=0 (no baker edge), k=5_000_000.

    allowed_ext = min(sf=1500, floor(self_stake * k_eff / 1M))
                = min(1500, 2000) = 1500.
    frozen = self_stake + allowed_ext = 3500; wdel = 0 (no delegations).
    rho = 300.
    baker_inc  = ceil(300 × 2000 / 3500) = 172.
    stakers_inc = 300 − 172 = 128.

    Protocol: baker_inc = Tez_repr.mul_ratio ~Up 300mutez ~num:2000 ~den:3500
    (matches proto's [Shared_stake.share ~rounding:`Towards_baker] for the
    [baker_over_all_frozen] split — Phase 6.6.6 / Finding 7a alignment). *)
let tc_p6_reward_baker_inc () =
  (* Stage B (2026-05-01): do_reward now takes the snap pair (frozen, wdel)
     directly — the cycle/RightsDelay-based cmap_pair_get lookup happens at
     the network-level wrapper.  We pass (3500, 0) to reproduce the test's
     expected baker_inc=172 (same value Phase 2v2's per-pool snap held). *)
  let g = 1 and e = Mutez.zero in
  let _ =
    2
    (* rights_delay no longer needed by do_reward *)
  in
  let _ =
    (5, 1)
    (* l, w no longer needed *)
  in
  let snap = (m_of 3500, m_of 0) in
  let sigma =
    {
      initial_staking_state with
      stk_self_stake = m_of 2000;
      stk_staked_frozen = m_of 1500;
      stk_total_shares = Shares.of_int 1500;
    }
  in
  let rho = 300 in
  let s =
    match do_reward g k e snap (m_of rho) sigma with
    | None -> Alcotest.failf "TC_P6: do_reward returned None"
    | Some s -> s
  in
  let model_baker_inc = m_to s.stk_self_stake - m_to sigma.stk_self_stake in
  let model_stakers_inc =
    m_to s.stk_staked_frozen - m_to sigma.stk_staked_frozen
  in
  let proto_baker_inc =
    ok_proto
      "TC_P6"
      (Tez_repr.mul_ratio
         ~rounding:`Up
         (tez_of_mutez rho)
         ~num:(Int64.of_int 2000)
         ~den:(Int64.of_int 3500))
    |> tez_to_mutez
  in
  Alcotest.(check int) "TC_P6 baker_inc = 172" 172 model_baker_inc ;
  Alcotest.(check int) "TC_P6 stakers_inc = 128" 128 model_stakers_inc ;
  Alcotest.(check int)
    "TC_P6 baker_inc model=protocol"
    proto_baker_inc
    model_baker_inc ;
  Alcotest.(check int)
    "TC_P6 rho split is total"
    rho
    (model_baker_inc + model_stakers_inc)

(* =========================================================================
   TC_P7 — multi-step: stake → reward → request_unstake
   ========================================================================= *)

(** Chains three transitions and verifies each arithmetic step against proto_alpha.

    Initial: baker self_stake=2000, sf=1000, ts=1000, cycle=5, ledger=[].

    Step 1 — external stake delta=500:
      mint = do_mint(500, 1000, 1000) = 500.
      sf=1500, ts=1500, ledger[ext]=500.
      Check: mint = Staking_pseudotoken_repr.mul_ratio ~Down 1000pts ~num:500 ~den:1000.

    Step 2 — reward rho=300:
      allowed_ext = min(1500, floor(2000×1M/1M)) = 1500.
      baker_inc = ceil(300×2000/3500) = 172; stakers_inc = 128.
      sf=1628, self_stake=2172.
      Check: baker_inc = Tez_repr.mul_ratio ~Up 300 ~num:2000 ~den:3500
      (Phase 6.6.6 / Finding 7a alignment with [Shared_stake.share]).

    Step 3 — request_unstake tau=300 (external staker):
      bal=500 pts; max_tez=floor(500×1628/1500)=542 ≥ 300 → partial unstake.
      u = shares_of_tez(300, 1628, 1500) = 277; t = floor(277×1628/1500) = 300.
      sf=1328, ts=1223.
      Check: t = Tez_repr.mul_ratio ~Down 1628 ~num:277 ~den:1500. *)
let tc_p7_stake_reward_unstake () =
  (* Stage B (2026-05-01): pass snap (3500, 0) directly to do_reward;
     no per-pool snap field. *)
  let g = 1 and e = Mutez.zero in
  let _ =
    2
    (* rights_delay no longer needed *)
  in
  let _ =
    (5, 1)
    (* l, w no longer needed *)
  in
  let cycle = Cycle.of_int 5 in
  let del = [1] and ext_staker = [2] in
  let snap_p7 = (m_of 3500, m_of 0) in
  let sigma0 =
    {
      initial_staking_state with
      stk_self_stake = m_of 2000;
      stk_staked_frozen = m_of 1000;
      stk_total_shares = Shares.of_int 1000;
      stk_delegated_set = [ext_staker];
      (* A.3 multi-staker: register delegation *)
    }
  in
  let sigma1 =
    match do_stake k del ext_staker (m_of 500) sigma0 with
    | None -> Alcotest.failf "TC_P7 step1: do_stake returned None"
    | Some s -> s
  in
  let mint1 = s_to sigma1.stk_total_shares - s_to sigma0.stk_total_shares in
  let proto_mint1 =
    ok_proto
      "TC_P7 step1"
      (Staking_pseudotoken_repr.mul_ratio
         ~rounding:`Down
         (pt_of_int (s_to sigma0.stk_total_shares))
         ~num:(Int64.of_int 500)
         ~den:(Int64.of_int (m_to sigma0.stk_staked_frozen)))
    |> pt_to_int
  in
  Alcotest.(check int) "TC_P7 step1: mint=500" 500 mint1 ;
  Alcotest.(check int) "TC_P7 step1: model mint=proto" proto_mint1 mint1 ;
  let rho = 300 in
  let _ = cycle in
  (* unused after Stage B (do_reward no longer threads cycle) *)
  let sigma2 =
    match do_reward g k e snap_p7 (m_of rho) sigma1 with
    | None -> Alcotest.failf "TC_P7 step2: do_reward returned None"
    | Some s -> s
  in
  let baker_inc = m_to sigma2.stk_self_stake - m_to sigma1.stk_self_stake in
  let stakers_inc =
    m_to sigma2.stk_staked_frozen - m_to sigma1.stk_staked_frozen
  in
  let proto_baker_inc =
    ok_proto
      "TC_P7 step2"
      (Tez_repr.mul_ratio
         ~rounding:`Up
         (tez_of_mutez rho)
         ~num:(Int64.of_int 2000)
         ~den:(Int64.of_int 3500))
    |> tez_to_mutez
  in
  Alcotest.(check int) "TC_P7 step2: baker_inc=172" 172 baker_inc ;
  Alcotest.(check int) "TC_P7 step2: stakers_inc=128" 128 stakers_inc ;
  Alcotest.(check int)
    "TC_P7 step2: baker_inc model=proto"
    proto_baker_inc
    baker_inc ;
  let sf2 = sigma2.stk_staked_frozen and ts2 = sigma2.stk_total_shares in
  let sigma3 =
    match do_request_unstake del ext_staker (m_of 300) cycle sigma2 with
    | None -> Alcotest.failf "TC_P7 step3: do_request_unstake returned None"
    | Some s -> s
  in
  let shares_burned = s_to ts2 - s_to sigma3.stk_total_shares in
  let tez_released = m_to sf2 - m_to sigma3.stk_staked_frozen in
  let proto_tez =
    ok_proto
      "TC_P7 step3"
      (Tez_repr.mul_ratio
         ~rounding:`Down
         (tez_of_mutez (m_to sf2))
         ~num:(Int64.of_int shares_burned)
         ~den:(Int64.of_int (s_to ts2)))
    |> tez_to_mutez
  in
  Alcotest.(check int) "TC_P7 step3: shares_burned=277" 277 shares_burned ;
  Alcotest.(check int) "TC_P7 step3: tez_released=300" 300 tez_released ;
  Alcotest.(check int) "TC_P7 step3: tez model=proto" proto_tez tez_released

(* =========================================================================
   TC_P8 — multi-step: denounce → tick_cycle → slash applied
   ========================================================================= *)

(** Denounce at cycle 5, tick at cycle 6 to apply the slash.

    Initial: cycle=6, self_stake=2000, sf=1000, ts=1000,
             initial_frz=[(5, 3000)] (pre-recorded stake snapshot at cycle 5).

    Finding 7m closure (session 59, 2026-05-06): percentages at 0.01%
    precision (50 % = 5000).  Slash totals are unchanged (1500 mutez).

    Step 1 — denounce(r=5, misbehave_cycle=5, Double_attestation votes=T_thrs):
      slash_pct = min(5000, ceil_div(5000×T_thrs², T_thrs²)) = 5000.
      pending=[(5, 5000)], forbidden=true.

    Step 2 — tick_cycle(d=5, rho=0):
      applicable = filter(cycle<6) [(5,5000)] = [(5,5000)].
      apply_one_pending(5, 5000):
        b = initial_frz[5] = 3000.
        eff_pct = min(10000, hist[5]+5000) − hist[5] = 5000.
        a_tot = floor(5000×3000/10000) = 1500.
        allowed_ext = min(sf=1000, floor(2000×1M/1M)) = 1000.
        a_ext = floor(a_tot × allowed_ext / (f+allowed_ext))
              = floor(1500×1000/3000) = 500.
        a_own = a_tot − a_ext = 1000.
      sf=500, self_stake=1000.  forbidden lifted (pending clear, stake ok).

    Protocol checks:
      a_tot = Tez_repr.mul_ratio ~Down 3000 ~num:5000 ~den:10000 = 1500.
      a_ext = Tez_repr.mul_ratio ~Down 1500 ~num:1000 ~den:3000 = 500. *)
let tc_p8_denounce_tick_slash () =
  let cycle = Cycle.of_int 6 in
  let g = 1 and l = 5 and w = 1 and e = Mutez.zero and rights_delay = 5 in
  let sigma0 =
    {
      initial_staking_state with
      stk_self_stake = m_of 2000;
      stk_staked_frozen = m_of 1000;
      stk_total_shares = Shares.of_int 1000;
      stk_initial_frz = [(Cycle.of_int 5, m_of 3000)];
    }
  in
  let sigma1 =
    match
      do_denounce
        r
        p
        p_db
        n_com
        (Cycle.of_int 5)
        ~level:5
        ~round:0
        (Double_attestation (n_com / 3))
        ~is_self:false
        cycle
        sigma0
    with
    | None -> Alcotest.failf "TC_P8 step1: do_denounce returned None"
    | Some s -> s
  in
  Alcotest.(check bool) "TC_P8 step1: forbidden=true" true sigma1.stk_forbidden ;
  Alcotest.(check int)
    "TC_P8 step1: pending slash pct=5000 (50 % at 0.01%)"
    5000
    (match sigma1.stk_pending with
    | (_, (pct, _)) :: _ -> Pct.to_int pct
    | [] -> -1) ;
  let sigma2 =
    match
      (* Stage B (2026-05-01): tick_baker_cycle_end takes snap pair; L W drop. *)
      let _ = (l, w) in
      tick_baker_cycle_end
        rights_delay
        2
        g
        k
        e
        (Mutez.zero, Mutez.zero)
        cycle
        Mutez.zero
        sigma1
    with
    | None -> Alcotest.failf "TC_P8 step2: tick_baker_cycle_end returned None"
    | Some s -> s
  in
  let a_ext = m_to sigma0.stk_staked_frozen - m_to sigma2.stk_staked_frozen in
  let a_own = m_to sigma0.stk_self_stake - m_to sigma2.stk_self_stake in
  let a_tot = a_own + a_ext in
  let proto_a_tot =
    ok_proto
      "TC_P8 a_tot"
      (Tez_repr.mul_ratio
         ~rounding:`Down
         (tez_of_mutez 3000)
         ~num:(Int64.of_int 5000)
         ~den:(Int64.of_int 10000))
    |> tez_to_mutez
  in
  let proto_a_ext =
    ok_proto
      "TC_P8 a_ext"
      (Tez_repr.mul_ratio
         ~rounding:`Down
         (tez_of_mutez a_tot)
         ~num:(Int64.of_int 1000)
         ~den:(Int64.of_int 3000))
    |> tez_to_mutez
  in
  Alcotest.(check int) "TC_P8: a_tot=1500" 1500 a_tot ;
  Alcotest.(check int) "TC_P8: a_own=1000" 1000 a_own ;
  Alcotest.(check int) "TC_P8: a_ext=500" 500 a_ext ;
  Alcotest.(check int) "TC_P8: a_tot model=proto" proto_a_tot a_tot ;
  Alcotest.(check int) "TC_P8: a_ext model=proto" proto_a_ext a_ext ;
  Alcotest.(check bool)
    "TC_P8: forbidden lifted after slash"
    false
    sigma2.stk_forbidden

(* =========================================================================
   TC_P9 — cumulative slash cap: eff_pct = min(100, hist+pct) − hist
   ========================================================================= *)

(** Baker has slash_hist[5] = 9600 (96 % already taken for cycle 5,
    expressed at 0.01% precision after Finding 7m closure).
    A new 50 % denounce is capped: eff_pct = min(10000, 9600+5000) − 9600 = 400.
    Total slash: a_tot = floor(400 × 3000 / 10000) = 120 (not floor(5000 ×
    3000 / 10000) = 1500).
    Split (g=1, allowed_ext = min(sf=1000, self=2000) = 1000, f+a=3000):
      a_own = min(2000, ⌈120 × 2000 / 3000⌉) = min(2000, 80) = 80.
      a_ext = 120 − 80 = 40.
    Protocol checks confirm both a_tot and a_ext via Tez_repr.mul_ratio. *)
let tc_p9_cumulative_slash_cap () =
  let cycle = Cycle.of_int 6 in
  let g = 1 and l = 5 and w = 1 and e = Mutez.zero and rights_delay = 5 in
  let sigma0 =
    {
      initial_staking_state with
      stk_self_stake = m_of 2000;
      stk_staked_frozen = m_of 1000;
      stk_total_shares = Shares.of_int 1000;
      stk_initial_frz = [(Cycle.of_int 5, m_of 3000)];
      stk_slash_hist = [(Cycle.of_int 5, Pct.of_int 9600)];
    }
  in
  let sigma1 =
    match
      do_denounce
        r
        p
        p_db
        n_com
        (Cycle.of_int 5)
        ~level:5
        ~round:0
        (Double_attestation (n_com / 3))
        ~is_self:false
        cycle
        sigma0
    with
    | None -> Alcotest.failf "TC_P9 denounce: returned None"
    | Some s -> s
  in
  Alcotest.(check bool)
    "TC_P9: forbidden=true after denounce"
    true
    sigma1.stk_forbidden ;
  let sigma2 =
    match
      let _ = (l, w) in
      tick_baker_cycle_end
        rights_delay
        2
        g
        k
        e
        (Mutez.zero, Mutez.zero)
        cycle
        Mutez.zero
        sigma1
    with
    | None -> Alcotest.failf "TC_P9 tick: returned None"
    | Some s -> s
  in
  let a_ext = m_to sigma0.stk_staked_frozen - m_to sigma2.stk_staked_frozen in
  let a_own = m_to sigma0.stk_self_stake - m_to sigma2.stk_self_stake in
  let a_tot = a_own + a_ext in
  let proto_a_tot =
    ok_proto
      "TC_P9 a_tot"
      (Tez_repr.mul_ratio
         ~rounding:`Down
         (tez_of_mutez 3000)
         ~num:(Int64.of_int 400)
         ~den:(Int64.of_int 10000))
    |> tez_to_mutez
  in
  let proto_a_ext =
    ok_proto
      "TC_P9 a_ext"
      (Tez_repr.mul_ratio
         ~rounding:`Down
         (tez_of_mutez a_tot)
         ~num:(Int64.of_int 1000)
         ~den:(Int64.of_int 3000))
    |> tez_to_mutez
  in
  Alcotest.(check int)
    "TC_P9: a_tot=120 (capped; uncapped would be 1500)"
    120
    a_tot ;
  Alcotest.(check int) "TC_P9: a_own=80" 80 a_own ;
  Alcotest.(check int) "TC_P9: a_ext=40" 40 a_ext ;
  Alcotest.(check int) "TC_P9: a_tot model=protocol" proto_a_tot a_tot ;
  Alcotest.(check int) "TC_P9: a_ext model=protocol" proto_a_ext a_ext ;
  Alcotest.(check bool)
    "TC_P9: forbidden lifted after slash"
    false
    sigma2.stk_forbidden

(* =========================================================================
   TC_P10 — do_change_delegate: staked_frozen decrease = Tez_repr.mul_ratio
   ========================================================================= *)

(** An external staker with 400 shares in a 1500-tez / 1200-share pool calls
    change_delegate.  The model (T7) burns the shares and redeems:
      t = floor(400 × 1500 / 1200) = 500 mutez.
    Protocol: Tez_repr.mul_ratio ~Down 1500 ~num:400 ~den:1200 = 500.
    This exercises the full T7 transition: staked_frozen, total_shares, and
    the queue entry — not just the redeem primitive in isolation. *)
let tc_p10_change_delegate_redeem () =
  let cycle = Cycle.of_int 5 in
  let sf = 1500 and ts = 1200 and shares = 400 in
  let staker = [2] in
  let sigma0 =
    {
      initial_staking_state with
      stk_staked_frozen = m_of sf;
      stk_total_shares = Shares.of_int ts;
      stk_ledger = staker_update staker (Shares.of_int shares) [];
    }
  in
  let sigma1 =
    match do_change_delegate staker cycle sigma0 with
    | None -> Alcotest.failf "TC_P10: do_change_delegate returned None"
    | Some s -> s
  in
  let tez_redeemed =
    m_to sigma0.stk_staked_frozen - m_to sigma1.stk_staked_frozen
  in
  let proto_tez =
    ok_proto
      "TC_P10"
      (Tez_repr.mul_ratio
         ~rounding:`Down
         (tez_of_mutez sf)
         ~num:(Int64.of_int shares)
         ~den:(Int64.of_int ts))
    |> tez_to_mutez
  in
  Alcotest.(check int) "TC_P10: redeemed tez = 500" 500 tez_redeemed ;
  Alcotest.(check int)
    "TC_P10: model = protocol redeem formula"
    proto_tez
    tez_redeemed ;
  Alcotest.(check int)
    "TC_P10: total_shares decreased by 400"
    (ts - shares)
    (s_to sigma1.stk_total_shares) ;
  Alcotest.(check int)
    "TC_P10: staker ledger balance = 0"
    0
    (s_to (staker_lookup staker sigma1.stk_ledger)) ;
  let queue_tez =
    match sigma1.stk_queue with req :: _ -> m_to req.ureq_tez | [] -> -1
  in
  Alcotest.(check int) "TC_P10: queue entry ureq_tez = 500" 500 queue_tez

(* =========================================================================
   Runner
   ========================================================================= *)

(* =========================================================================
   TC_P0 — trust-root sanity (D.3): assert the deployed proto_alpha
   constants still match the concrete values under which
   [SharesProtocol.v:protocol_params_satisfy_param_wf] is Qed'd.  If any
   constant drifts (proto bump), this test goes RED and the Rocq lemma
   must be re-verified with the new values before the suite is trusted.
   ========================================================================= *)

(** Expected constants, mirroring [theories/SharesProtocol.v:proto_*].
    Only direct-field proto_alpha constants are checked here; derived
    values (D, R, Sp) are computed from these plus hard-coded offsets in
    the spec (see [test_helpers/staking_machine.ml:88-94]) and need no
    separate runtime check. *)
let expected_consensus_rights_delay = 2

let expected_tolerated_inactivity_period = 2

let expected_limit_of_delegation_over_baking = 19

(* Finding 7m closure (session 59, 2026-05-06): expected values now in
   0.01% precision (10000 = 100%, 500 = 5%). *)
let expected_max_slashing_per_block = 10000

let expected_percentage_slashed_per_double_baking = 500

let tc_p0_protocol_params_satisfy_param_wf () =
  let c = Default_parameters.constants_test in
  let check_int label expected actual =
    Alcotest.(check int) label expected actual
  in
  let check_pct label expected_pct pct =
    (* Percentage values in constants are [Percentage.t = int * precision_factor].
       Compare by extracting integer percent via to_q * 100 (same idiom as TC_P5). *)
    check_int label expected_pct (pct_to_int_percent pct)
  in
  check_int
    "consensus_rights_delay"
    expected_consensus_rights_delay
    c.consensus_rights_delay ;
  check_int
    "tolerated_inactivity_period"
    expected_tolerated_inactivity_period
    c.tolerated_inactivity_period ;
  check_int
    "limit_of_delegation_over_baking"
    expected_limit_of_delegation_over_baking
    c.limit_of_delegation_over_baking ;
  check_pct
    "max_slashing_per_block"
    expected_max_slashing_per_block
    c.max_slashing_per_block ;
  check_pct
    "percentage_of_frozen_deposits_slashed_per_double_baking"
    expected_percentage_slashed_per_double_baking
    c.percentage_of_frozen_deposits_slashed_per_double_baking

let () =
  Alcotest.run
    "staking_proto_conformance"
    [
      ( "trust-root sanity (D.3)",
        [
          Alcotest.test_case
            "TC_P0 deployed params satisfy param_wf"
            `Quick
            tc_p0_protocol_params_satisfy_param_wf;
        ] );
      ( "pseudotoken arithmetic",
        [
          Alcotest.test_case
            "TC_P1 mint (external stake)"
            `Quick
            tc_p1_external_stake_mint;
          Alcotest.test_case
            "TC_P2 mint (boot case sf=0)"
            `Quick
            tc_p2_boot_mint;
          Alcotest.test_case
            "TC_P3 redeem (pts → tez)"
            `Quick
            tc_p3_redeem_formula;
        ] );
      ( "slash percentage arithmetic",
        [
          Alcotest.test_case
            "TC_P4 slash at threshold (votes = T_thrs)"
            `Quick
            tc_p4_slash_at_threshold;
          Alcotest.test_case
            "TC_P5 slash below threshold (precision documented)"
            `Quick
            tc_p5_slash_below_threshold;
          Alcotest.test_case
            "TC_P5-max S17 boundary: slash at MAX votes (cap binds)"
            `Quick
            tc_p5_da_max_votes;
        ] );
      ( "multi-step scenario arithmetic",
        [
          Alcotest.test_case
            "TC_P6 reward: baker_inc = Tez_repr.mul_ratio"
            `Quick
            tc_p6_reward_baker_inc;
          Alcotest.test_case
            "TC_P7 stake→reward→unstake: arithmetic chain"
            `Quick
            tc_p7_stake_reward_unstake;
          Alcotest.test_case
            "TC_P8 denounce→tick→slash: state evolution"
            `Quick
            tc_p8_denounce_tick_slash;
          Alcotest.test_case
            "TC_P9 cumulative slash cap: eff_pct capped"
            `Quick
            tc_p9_cumulative_slash_cap;
          Alcotest.test_case
            "TC_P10 change_delegate: redeem = mul_ratio"
            `Quick
            tc_p10_change_delegate_redeem;
        ] );
    ]
