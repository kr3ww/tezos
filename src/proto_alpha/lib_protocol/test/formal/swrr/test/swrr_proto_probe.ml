(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** SWRR proof-strategy PROBE — runs on the REAL proto_alpha [Swrr_sampler].

    Component:  Protocol (SWRR) / formal spec — exploratory triage
    Invocation:
      dune exec src/proto_alpha/lib_protocol/test/formal/swrr/test/\
swrr_proto_probe.exe

    This is NOT a conformance test and NOT validation (see
    CONFORMANCE_POLICY.md §"Exploratory screens must run the proto code").
    It is a GO/NO-GO triage: it answers, on the ACTUAL protocol selection
    code, the questions the 33 reimpl-based [experiments/a2_sweep] screens
    were trying to answer — so we stop trusting a hand-reimplemented tick.

    Method (faithful, no tick reimplementation):
      1. Init a chain with [n_delegates] bootstrap delegates, SWRR enabled,
         [blocks_per_cycle] bumped to [r_blocks] (>= any synthetic S0 we use,
         so one proto cycle covers a full SWRR period P = S0).
      2. Harvest the real [Raw_context.consensus_pk] of each bootstrap
         delegate via [Delegate_consensus_key.active_pubkey_for_cycle].
      3. For each synthetic small-integer stake distribution:
         - reset [SWRR_credit] for the involved delegates to 0 (clean
           genesis priors);
         - call the REAL [Swrr_sampler.select_bakers_at_cycle_end] with
           synthetic [stakes_pk] / [total_stake_weight] on a fresh cycle;
         - read back proto's [Storage.Stake.Selected_bakers] (the win
           sequence) and reconstruct the EXACT per-tick credit orbit via the
           Nemkovych identity  c_d(n) = n*s_d - k_d(n)*S0  (clean genesis),
           where k_d(n) = #wins of d in the first n selections;
         - self-check: reconstructed c_d(R) must equal proto's stored
           [SWRR_credit] (guards the reconstruction).
      4. Aggregate, over all ticks of all distributions:
         - sup max|c|/S0                (reachable ceiling — vs reimpl's claim)
         - sup A^{(1)}/S0, sup A^{(2)}/S0   (top-two augmented priorities)
         - max #{c+s >= S0}             (I2 at the S0 threshold)
         - max #{c+s >= 2*S0}           (at_most_one_near2S0 = the F-02 gate)

    The §6.12.6 GATE: does I2 (at most one delegate above a threshold) ever
    break on the proto orbit?  This decides whether the reachable-win-count /
    balanced-words proof route is worth the Rocq investment. *)

open Protocol
open Tezos_alpha_test_helpers
module FA = Environment.FallbackArray

let wrap = Environment.wrap_tzresult

(* lift a protocol-env [tzresult Lwt.t] into the top-level [tzresult Lwt.t]. *)
let lift_proto (m : 'a Environment.Error_monad.tzresult Lwt.t) :
    'a tzresult Lwt.t =
  let open Lwt_syntax in
  let* r = m in
  Lwt.return (wrap r)

(* ---- constants: SWRR on, consensus quorum off, blocks_per_cycle bumped ----
   cont. 92: bumped 252 -> 400 to admit the adversarial many-tinies family
   (S0 up to 330), which the original D<=8 / S0<=252 sweep never reached. *)
let r_blocks = 400l

let probe_constants () =
  let c = Tezos_protocol_alpha_parameters.Default_parameters.constants_test in
  {
    c with
    swrr_new_baker_lottery_enable = true;
    consensus_threshold_size = 0;
    blocks_per_cycle = r_blocks;
  }

(* ---- synthetic stake distributions (small integers, S0 <= r_blocks) ---- *)

(* non-decreasing stake vectors length d, entries in [lo, hi] *)
let rec gen_vecs d hi lo =
  if d = 0 then [[]]
  else
    List.concat_map
      (fun v -> List.map (fun tl -> v :: tl) (gen_vecs (d - 1) hi v))
      (Stdlib.List.init (hi - lo + 1) (fun i -> lo + i))

let cap_ok stakes =
  let s0 = List.fold_left ( + ) 0 stakes in
  let mx = List.fold_left max 0 stakes in
  s0 > 0 && 3 * mx <= s0 && s0 <= Int32.to_int r_blocks

(* random-ish cap-satisfying multisets D=4..8 + the adversarial [1^a; g^b]
   structured family (the CE-OVER / cont.73 corner). *)
let distributions max_delegates =
  let random =
    List.concat_map
      (fun d ->
        let hi = if d <= 6 then 8 else 5 in
        List.filter cap_ok (gen_vecs d hi 1))
      (List.filter (fun d -> d <= max_delegates) [4; 5; 6; 7; 8])
  in
  let structured =
    let acc = ref [] in
    for a = 1 to 4 do
      for b = 2 to 4 do
        if a + b <= max_delegates then
          for g = 2 to 80 do
            let stakes =
              Stdlib.List.init a (fun _ -> 1) @ Stdlib.List.init b (fun _ -> g)
            in
            if cap_ok stakes then acc := stakes :: !acc
          done
      done
    done ;
    !acc
  in
  (* CE-OVER explicit + equal-stakes *)
  let extra =
    List.filter
      (fun s -> List.length s <= max_delegates && cap_ok s)
      [[1; 1; 1; 8; 8; 8]; [1; 1; 1; 1]; [1; 1; 1; 1; 1]; [3; 3; 3; 1]]
  in
  random @ structured @ extra

(* mainnet-SHAPE distributions: skewed (power-law-ish), cap-satisfying, S0 near
   the full period.  Stands in for the TzKT bakingPower distribution within the
   ≤ [max_delegates] bootstrap-delegate budget (mainnet's top baker is ~10% of
   S0, well under the 1/3 cap; these keep the same flat-tailed shape).  Retires
   the [mainnet_sweep.ml] reimpl screen — measured here on the real proto. *)
let mainnet_shapes max_delegates =
  List.filter
    (fun s -> List.length s <= max_delegates && cap_ok s)
    [
      [10; 15; 20; 25; 30; 40; 50; 60];
      (* S0=250, top 24%   *)
      [20; 20; 25; 30; 35; 40; 40; 40];
      (* S0=250, top 16%, flat mid-band *)
      [4; 4; 5; 6; 7; 9; 11; 14];
      (* S0=60,  top 23%   *)
      [8; 12; 16; 20; 28; 36; 44; 56];
      (* S0=220, top 25%   *)
    ]

(* cont. 92 ADVERSARIAL many-tinies family: k near-cap bigs + many stake-1
   delegates.  This is the family the faithful [tick_mtf] model predicts breaks
   the prior "ceiling 1.23·S0" claim (which was measured only for D<=8, S0<=252):
   the many tinies lengthen the orbit and let the bigs fall further behind.
   Predicted (tick_mtf): ceiling ~1.44·S0, A^{(2)} ~1.44·S0, A^{(1)} ~1.76·S0,
   still #{c+s>=2S0}=0.  Verified here on the REAL Swrr_sampler. *)
let adversarial max_delegates =
  let big b s t = Stdlib.List.init b (fun _ -> s) @ Stdlib.List.init t (fun _ -> 1) in
  List.filter
    (fun s -> List.length s <= max_delegates && cap_ok s)
    [
      big 3 100 30;  (* D=33 S0=330 *)
      big 3 100 12;  (* D=15 S0=312 *)
      big 3 80 20;   (* D=23 S0=260 *)
      big 3 60 30;   (* D=33 S0=210 *)
      big 3 40 28;   (* D=31 S0=148 *)
      big 4 30 18;   (* D=22 S0=138 *)
      big 3 50 24;   (* D=27 S0=174 *)
      big 2 60 24;   (* D=26 S0=144 *)
    ]

(* F-03 / P3 witnesses: cap-satisfying configs in which the certified
   extraction (swrr_p3_screen) found a consecutive winner with stake fraction
   BELOW 1/3 — corroborated here on the REAL Swrr_sampler.  Structure: one
   slightly-larger delegate (≤ S0/3) among many near-equal smaller ones. *)
let p3_witnesses max_delegates =
  List.filter
    (fun s -> List.length s <= max_delegates && cap_ok s)
    [
      [1; 4; 4; 4; 6];                  (* S0=19  rep stake 6  f=0.316 *)
      [1; 3; 3; 3; 3; 6];               (* S0=19  rep stake 6  f=0.316 *)
      [1; 1; 3; 3; 3; 3; 6];            (* S0=20  rep stake 6  f=0.300 *)
      [1; 1; 1; 3; 3; 3; 3; 6];         (* S0=21  rep stake 6  f=0.286 *)
      [3; 10; 10; 10; 10; 10; 10; 12];  (* S0=75  rep stake 12 f=0.160 *)
      [2; 2; 2; 2; 2; 4];               (* S0=14  rep stake 4  f=0.286 (wrap) *)
    ]

(* ---- per-distribution proto run + orbit reconstruction ---- *)

type agg = {
  mutable sup_ceiling : float;
  mutable sup_a1 : float;
  mutable sup_a2 : float;
  mutable max_above_s0 : int;
  mutable max_above_2s0 : int;
  mutable n_runs : int;
  mutable recon_mismatches : int;
  mutable witness_above_s0 : (int list * int) option; (* (stakes, count) *)
  mutable witness_ceiling : (int list * float) option;
  (* ---- R-pillar (cont. 75): win-count / periodicity ---- *)
  mutable sup_disc : float;
      (* sup over (n,d) of |k_d(n) − n·w_d|, the balanced-words discrepancy.
         Equal to [sup_ceiling] by Nemkovych (clean genesis) — reported in the
         win-count coordinate of the live §6.10/§6.12 proof route, and as a
         cross-check on the orbit reconstruction. *)
  mutable sup_deficit : float;
      (* sup (n·w_d − k_d) = sup c_d/S0: most under-served (positive credit).
         This is the one-sided quantity the 2·S0 Hypothesis bounds. *)
  mutable sup_surplus : float;
      (* sup (k_d − n·w_d) = sup −c_d/S0: most over-served (negative credit). *)
  mutable periodicity_checks : int;
  mutable periodicity_violations : int;
      (* state(S0) = genesis (all credits 0) ⟺ every d won exactly s_d times in
         the first S0 ticks ⟺ orbit period P divides S0.  Violations = 0
         confirms P = S0 on the proto orbit (§6.10 table, F-06). *)
  mutable witness_deficit : (int list * float) option;
  (* ---- F-03 (P3 / no_consecutive_repeats): consecutive equal winners ---- *)
  mutable p3_repeats : int;            (* total consecutive-equal-winner pairs *)
  mutable p3_repeats_interior : int;   (* of which strictly mid-period         *)
  mutable p3_min_frac : float;         (* smallest repeater stake fraction     *)
  mutable p3_min_witness : (int list * int * float * bool) option;
      (* (stakes, repeater_idx, frac, interior?) for the smallest-frac repeat  *)
}

let rec gcd a b = if b = 0 then a else gcd b (a mod b)

let arr_gcd a =
  Array.fold_left gcd 0 a

let fresh_agg () =
  {
    sup_ceiling = 0.;
    sup_a1 = 0.;
    sup_a2 = 0.;
    max_above_s0 = 0;
    max_above_2s0 = 0;
    n_runs = 0;
    recon_mismatches = 0;
    witness_above_s0 = None;
    witness_ceiling = None;
    sup_disc = 0.;
    sup_deficit = neg_infinity;
    sup_surplus = neg_infinity;
    periodicity_checks = 0;
    periodicity_violations = 0;
    witness_deficit = None;
    p3_repeats = 0;
    p3_repeats_interior = 0;
    p3_min_frac = infinity;
    p3_min_witness = None;
  }

(* reconstruct the orbit from proto's win sequence [wins] (delegate index per
   tick, length R) and the stake vector, and fold the per-tick statistics. *)
let analyse_orbit agg ~stakes ~(wins : int array) =
  let d = List.length stakes in
  let s = Array.of_list stakes in
  let s0 = Array.fold_left ( + ) 0 s in
  let s0f = float_of_int s0 in
  let r = Array.length wins in
  let k = Array.make d 0 in
  (* credit c_d(n) = n*s_d - k_d(n)*S0 ; evaluate at every n in [0, r] *)
  let eval_n n =
    let ceiling = ref 0. and a1 = ref neg_infinity and a2 = ref neg_infinity in
    let above_s0 = ref 0 and above_2s0 = ref 0 in
    for i = 0 to d - 1 do
      let c = (n * s.(i)) - (k.(i) * s0) in
      let absc = float_of_int (abs c) /. s0f in
      if absc > !ceiling then ceiling := absc ;
      (* R-pillar: win-count discrepancy |k_d(n) − n·w_d| = |c_d|/S0, and its
         signed one-sided halves (deficit = c/S0, surplus = −c/S0). *)
      let signed = float_of_int c /. s0f in
      if absc > agg.sup_disc then agg.sup_disc <- absc ;
      if signed > agg.sup_deficit then (
        agg.sup_deficit <- signed ;
        agg.witness_deficit <- Some (stakes, signed)) ;
      if -.signed > agg.sup_surplus then agg.sup_surplus <- -.signed ;
      let prio = c + s.(i) in
      let pr = float_of_int prio /. s0f in
      if pr > !a1 then (
        a2 := !a1 ;
        a1 := pr)
      else if pr > !a2 then a2 := pr ;
      if prio >= s0 then incr above_s0 ;
      if prio >= 2 * s0 then incr above_2s0
    done ;
    if !ceiling > agg.sup_ceiling then agg.sup_ceiling <- !ceiling ;
    if !a1 > agg.sup_a1 then agg.sup_a1 <- !a1 ;
    if !a2 > agg.sup_a2 then agg.sup_a2 <- !a2 ;
    if !above_s0 > agg.max_above_s0 then (
      agg.max_above_s0 <- !above_s0 ;
      agg.witness_above_s0 <- Some (stakes, !above_s0)) ;
    if !above_2s0 > agg.max_above_2s0 then agg.max_above_2s0 <- !above_2s0 ;
    if !ceiling > match agg.witness_ceiling with Some (_, c) -> c | None -> 0.
    then agg.witness_ceiling <- Some (stakes, !ceiling)
  in
  (* n = 0 state (all credits 0) then advance *)
  eval_n 0 ;
  for n = 0 to r - 1 do
    let w = wins.(n) in
    if w >= 0 && w < d then k.(w) <- k.(w) + 1 ;
    eval_n (n + 1)
  done ;
  (* R-pillar: periodicity P = S0.  state(S0) = genesis  ⟺  c_d(S0) = 0 ∀d
     ⟺  every d won exactly s_d times in the first S0 ticks.  Checkable since
     S0 ≤ r (cap_ok: s0 ≤ r_blocks). *)
  if s0 <= r then (
    let k_s0 = Array.make d 0 in
    for n = 0 to s0 - 1 do
      let w = wins.(n) in
      if w >= 0 && w < d then k_s0.(w) <- k_s0.(w) + 1
    done ;
    agg.periodicity_checks <- agg.periodicity_checks + 1 ;
    let returns_to_genesis = ref true in
    for i = 0 to d - 1 do
      if k_s0.(i) <> s.(i) then returns_to_genesis := false
    done ;
    if not !returns_to_genesis then
      agg.periodicity_violations <- agg.periodicity_violations + 1) ;
  (* F-03 / P3: scan proto's win sequence for consecutive equal winners.
     period = S0/gcd(stakes); a pair at index n is a period-wrap iff
     n mod period = 0, else strictly interior (unimpeachable, mid-period). *)
  let period = s0 / arr_gcd s in
  for n = 1 to r - 1 do
    if wins.(n) >= 0 && wins.(n) = wins.(n - 1) then begin
      let id = wins.(n) in
      let frac = float_of_int s.(id) /. s0f in
      let interior = period > 0 && n mod period <> 0 in
      agg.p3_repeats <- agg.p3_repeats + 1 ;
      if interior then agg.p3_repeats_interior <- agg.p3_repeats_interior + 1 ;
      if frac < agg.p3_min_frac then begin
        agg.p3_min_frac <- frac ;
        agg.p3_min_witness <- Some (stakes, id, frac, interior)
      end
    end
  done ;
  (* return reconstructed final credit per delegate index for the self-check *)
  Array.init d (fun i -> (r * s.(i)) - (k.(i) * s0))

(* ---- the proto driver ---- *)

let run () =
  let open Lwt_result_syntax in
  let constants = probe_constants () in
  let n_delegates = 34 in
  let* block, _contracts =
    Context.init_with_constants_n constants n_delegates
  in
  let constants = block.constants in
  let r = Int32.to_int constants.blocks_per_cycle in
  let* alpha_ctxt = Block.get_alpha_ctxt block in
  let raw_ctxt = Alpha_context.Internal_for_tests.to_raw alpha_ctxt in
  (* delegate pkhs in storage *)
  let*! known_pkhs =
    Storage.Delegates.fold
      raw_ctxt
      ~order:`Undefined
      ~init:[]
      ~f:(fun pkh acc -> Lwt.return (pkh :: acc))
  in
  let pkhs = Array.of_list known_pkhs in
  let n_real = Array.length pkhs in
  (* harvest consensus_pk for each delegate at the root cycle *)
  let cycle0 = Cycle_repr.root in
  let* consensus_pks =
    List.map_es
      (fun pkh ->
        lift_proto
          (Delegate_consensus_key.active_pubkey_for_cycle raw_ctxt pkh cycle0))
      (Array.to_list pkhs)
  in
  let consensus_pks = Array.of_list consensus_pks in
  let pkh_to_idx pkh =
    let r = ref (-1) in
    Array.iteri
      (fun i p -> if Signature.Public_key_hash.equal p pkh then r := i)
      pkhs ;
    !r
  in
  (* one proto call per distribution; fresh cycle each time to avoid the
     [Selected_bakers] init-collision.  [rev] reverses the [stakes_pk] order
     fed to the sampler: proto's real order is storage-iteration order (the
     cons-reversal of [get_stakes] at [delegate_sampler.ml:382]), so neither
     ascending nor descending is canonical — running both BRACKETS the
     tie-resolution under proto's internal move-to-front and shows the bound is
     order-insensitive (retires the ordering caveat of cont. 74). *)
  let run_one ~agg ~rev (ctxt, cyc_off) stakes0 =
    let stakes = if rev then List.rev stakes0 else stakes0 in
    let d = List.length stakes in
    let used_pkhs = Array.to_list (Array.sub pkhs 0 d) in
    (* reset priors to clean genesis *)
    let* ctxt =
      lift_proto
        (Swrr_sampler.reset_credit_for_deactivated_delegates ctxt used_pkhs)
    in
    let s0 = List.fold_left ( + ) 0 stakes in
    let stakes_pk =
      List.mapi (fun i st -> (consensus_pks.(i), Int64.of_int st)) stakes
    in
    let target_cycle = Cycle_repr.add cycle0 (10 + cyc_off) in
    let* ctxt =
      lift_proto
        (Swrr_sampler.select_bakers_at_cycle_end
           ctxt
           ~target_cycle
           ~stakes_pk
           ~total_stake_weight:(Int64.of_int s0))
    in
    let*! sb = Storage.Stake.Selected_bakers.find ctxt target_cycle in
    let*? sb_opt = wrap sb in
    let selected =
      match sb_opt with
      | Some fa -> fa
      | None -> Alcotest.failf "probe: Selected_bakers missing"
    in
    let wins =
      Array.init r (fun i ->
          let cpk : Raw_context.consensus_pk = FA.get selected i in
          pkh_to_idx cpk.delegate)
    in
    let recon_final = analyse_orbit agg ~stakes ~wins in
    (* self-check vs proto's stored SWRR_credit *)
    let* () =
      List.fold_left_es
        (fun () i ->
          let* cr =
            lift_proto
              (Storage.Contract.SWRR_credit.find
                 ctxt
                 (Contract_repr.Implicit pkhs.(i)))
          in
          let proto_c = Option.value ~default:Z.zero cr in
          if not (Z.equal proto_c (Z.of_int recon_final.(i))) then
            agg.recon_mismatches <- agg.recon_mismatches + 1 ;
          return ())
        ()
        (Stdlib.List.init d (fun i -> i))
    in
    agg.n_runs <- agg.n_runs + 1 ;
    return (ctxt, cyc_off + 1)
  in
  let agg_asc = fresh_agg () in
  let agg_desc = fresh_agg () in
  let agg_main = fresh_agg () in
  let agg_adv = fresh_agg () in
  let agg_p3 = fresh_agg () in
  let dists = distributions n_real in
  let mains = mainnet_shapes n_real in
  let advs = adversarial n_real in
  let p3s = p3_witnesses n_real in
  (* Pass 1: every distribution, ascending stake order. *)
  let* acc =
    List.fold_left_es (run_one ~agg:agg_asc ~rev:false) (raw_ctxt, 0) dists
  in
  (* Pass 2: same distributions, descending stake order (order-robustness). *)
  let* acc = List.fold_left_es (run_one ~agg:agg_desc ~rev:true) acc dists in
  (* Pass 3: mainnet-shape distributions. *)
  let* acc = List.fold_left_es (run_one ~agg:agg_main ~rev:false) acc mains in
  (* Pass 4 (cont. 92): adversarial many-tinies family, ascending + descending. *)
  let* acc = List.fold_left_es (run_one ~agg:agg_adv ~rev:false) acc advs in
  let* acc =
    List.fold_left_es (run_one ~agg:agg_adv ~rev:true) acc advs
  in
  (* Pass 5 (F-03): the P3 below-1/3 consecutive-winner witnesses, both orders. *)
  let* acc = List.fold_left_es (run_one ~agg:agg_p3 ~rev:false) acc p3s in
  let* (_ctxt : Raw_context.t), _ =
    List.fold_left_es (run_one ~agg:agg_p3 ~rev:true) acc p3s
  in
  let print_agg label agg =
    Printf.printf "\n  -- %s (%d runs) --\n" label agg.n_runs ;
    Printf.printf
      "     recon mismatches vs proto SWRR_credit: %d (must be 0)\n"
      agg.recon_mismatches ;
    Printf.printf "     sup max|c|/S0   = %.4f\n" agg.sup_ceiling ;
    Printf.printf "     sup A^{(1)}/S0  = %.4f\n" agg.sup_a1 ;
    Printf.printf "     sup A^{(2)}/S0  = %.4f\n" agg.sup_a2 ;
    Printf.printf "     max #{c+s >= S0}   (I2 @ S0)   = %d\n" agg.max_above_s0 ;
    Printf.printf "     max #{c+s >= 2*S0} (F-02 gate) = %d\n" agg.max_above_2s0 ;
    (* R-pillar: win-count discrepancy + periodicity *)
    Printf.printf
      "     sup |k_d(n)-n*w_d| (win-count discrepancy) = %.4f\n"
      agg.sup_disc ;
    Printf.printf
      "     sup deficit (n*w_d-k_d = c/S0)  = %.4f\n"
      agg.sup_deficit ;
    Printf.printf
      "     sup surplus (k_d-n*w_d = -c/S0) = %.4f\n"
      agg.sup_surplus ;
    Printf.printf
      "     periodicity P=S0: %d/%d runs return to genesis at n=S0 (%d \
       violations)\n"
      (agg.periodicity_checks - agg.periodicity_violations)
      agg.periodicity_checks
      agg.periodicity_violations ;
    (* F-03 / P3 line *)
    Printf.printf
      "     F-03 consecutive winners: %d pairs (%d interior); min repeater \
       frac=%s\n"
      agg.p3_repeats agg.p3_repeats_interior
      (if agg.p3_min_frac = infinity then "n/a"
       else Printf.sprintf "%.4f" agg.p3_min_frac) ;
    (match agg.p3_min_witness with
    | Some (s, id, f, interior) ->
        Printf.printf
          "       witness: stakes=[%s] repeater=id%d (stake %d) f=%.4f %s%s\n"
          (String.concat ";" (List.map string_of_int s))
          id
          (Stdlib.List.nth s id)
          f
          (if interior then "INTERIOR" else "wrap")
          (if f < 1.0 /. 3.0 then "  *** f < 1/3 ⟹ LaTeX P3 FALSE ***" else "")
    | None -> ()) ;
    match agg.witness_ceiling with
    | Some (s, c) ->
        Printf.printf
          "     ceiling witness: stakes=[%s] max|c|/S0=%.4f\n"
          (String.concat ";" (List.map string_of_int s))
          c
    | None -> ()
  in
  Printf.printf
    "\n==== SWRR PROTO PROBE (real Swrr_sampler, blocks_per_cycle=%d) ====\n"
    r ;
  Printf.printf "  delegates harvested: %d\n" n_real ;
  print_agg "G-pillar + R-pillar : ASCENDING stake order" agg_asc ;
  print_agg "order-robustness    : DESCENDING stake order" agg_desc ;
  print_agg "mainnet-SHAPE        : skewed power-law-ish" agg_main ;
  print_agg "ADVERSARIAL (cont.92): many-tinies, D up to 33" agg_adv ;
  print_agg "F-03 P3 WITNESSES    : below-1/3 consecutive winners" agg_p3 ;
  Printf.printf
    "\n\
    \  READ:\n\
    \  - max #{c+s>=2*S0} >= 2 would REFUTE at_most_one_near2S0 on the proto\n\
    \    orbit (kills the 2*S0 route).  = 0 CONFIRMS the §6.12.6 gate.\n\
    \  - sup |k_d(n)-n*w_d| = sup max|c|/S0 (Nemkovych): the balanced-words\n\
    \    discrepancy of the reachable win-count vectors (live §6.10/§6.12 \
     route).\n\
    \  - periodicity violations > 0 would REFUTE P=S0 (F-06).\n\
    \  - ASC vs DESC sups differing materially would show order-sensitivity;\n\
    \    matching sups confirm the bound is tie-break-robust.\n" ;
  return ()

let () =
  match Lwt_main.run (run ()) with
  | Ok () -> ()
  | Error err ->
      Format.eprintf "probe error: %a@." Error_monad.pp_print_trace err ;
      exit 1
