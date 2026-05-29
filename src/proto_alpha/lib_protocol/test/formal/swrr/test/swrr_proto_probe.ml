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

(* ---- constants: SWRR on, consensus quorum off, blocks_per_cycle bumped ---- *)
let r_blocks = 252l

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
}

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
      let prio = c + s.(i) in
      let pr = float_of_int prio /. s0f in
      if pr > !a1 then begin
        a2 := !a1 ;
        a1 := pr
      end
      else if pr > !a2 then a2 := pr ;
      if prio >= s0 then incr above_s0 ;
      if prio >= 2 * s0 then incr above_2s0
    done ;
    if !ceiling > agg.sup_ceiling then agg.sup_ceiling <- !ceiling ;
    if !a1 > agg.sup_a1 then agg.sup_a1 <- !a1 ;
    if !a2 > agg.sup_a2 then agg.sup_a2 <- !a2 ;
    if !above_s0 > agg.max_above_s0 then begin
      agg.max_above_s0 <- !above_s0 ;
      agg.witness_above_s0 <- Some (stakes, !above_s0)
    end ;
    if !above_2s0 > agg.max_above_2s0 then agg.max_above_2s0 <- !above_2s0 ;
    if !ceiling > (match agg.witness_ceiling with Some (_, c) -> c | None -> 0.)
    then agg.witness_ceiling <- Some (stakes, !ceiling)
  in
  (* n = 0 state (all credits 0) then advance *)
  eval_n 0 ;
  for n = 0 to r - 1 do
    let w = wins.(n) in
    if w >= 0 && w < d then k.(w) <- k.(w) + 1 ;
    eval_n (n + 1)
  done ;
  (* return reconstructed final credit per delegate index for the self-check *)
  Array.init d (fun i -> (r * s.(i)) - (k.(i) * s0))

(* ---- the proto driver ---- *)

let run () =
  let open Lwt_result_syntax in
  let constants = probe_constants () in
  let n_delegates = 8 in
  let* block, _contracts = Context.init_with_constants_n constants n_delegates in
  let constants = block.constants in
  let r = Int32.to_int constants.blocks_per_cycle in
  let* alpha_ctxt = Block.get_alpha_ctxt block in
  let raw_ctxt = Alpha_context.Internal_for_tests.to_raw alpha_ctxt in
  (* delegate pkhs in storage *)
  let*! known_pkhs =
    Storage.Delegates.fold raw_ctxt ~order:`Undefined ~init:[] ~f:(fun pkh acc ->
        Lwt.return (pkh :: acc))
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
  let agg = fresh_agg () in
  let dists = distributions n_real in
  (* one proto call per distribution; fresh cycle each time to avoid the
     Selected_bakers init-collision *)
  let* (_ctxt : Raw_context.t), _ =
    List.fold_left_es
      (fun (ctxt, cyc_off) stakes ->
        let d = List.length stakes in
        let used_pkhs = Array.to_list (Array.sub pkhs 0 d) in
        (* reset priors to clean genesis *)
        let* ctxt =
          lift_proto
            (Swrr_sampler.reset_credit_for_deactivated_delegates ctxt used_pkhs)
        in
        let s0 = List.fold_left ( + ) 0 stakes in
        let stakes_pk =
          List.mapi
            (fun i st -> (consensus_pks.(i), Int64.of_int st))
            stakes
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
        return (ctxt, cyc_off + 1))
      (raw_ctxt, 0)
      dists
  in
  Printf.printf
    "\n==== SWRR PROTO PROBE (real Swrr_sampler, blocks_per_cycle=%d) ====\n" r ;
  Printf.printf "  delegates harvested: %d ; distributions run: %d\n" n_real
    agg.n_runs ;
  Printf.printf "  reconstruction mismatches vs proto SWRR_credit: %d (must be 0)\n"
    agg.recon_mismatches ;
  Printf.printf "  sup max|c|/S0   = %.4f\n" agg.sup_ceiling ;
  Printf.printf "  sup A^{(1)}/S0  = %.4f\n" agg.sup_a1 ;
  Printf.printf "  sup A^{(2)}/S0  = %.4f\n" agg.sup_a2 ;
  Printf.printf "  max #{c+s >= S0}    (I2 @ S0)   = %d\n" agg.max_above_s0 ;
  Printf.printf "  max #{c+s >= 2*S0}  (F-02 gate) = %d\n" agg.max_above_2s0 ;
  (match agg.witness_ceiling with
  | Some (s, c) ->
      Printf.printf "  ceiling witness: stakes=[%s] max|c|/S0=%.4f\n"
        (String.concat ";" (List.map string_of_int s)) c
  | None -> ()) ;
  Printf.printf
    "\n  READ: max #{c+s>=2*S0} >= 2 would REFUTE at_most_one_near2S0 on the proto\n\
    \  orbit (kills the I2 route).  = 1 (or 0) CONFIRMS the §6.12.6 gate.\n" ;
  return ()

let () =
  match Lwt_main.run (run ()) with
  | Ok () -> ()
  | Error err ->
      Format.eprintf "probe error: %a@." Error_monad.pp_print_trace err ;
      exit 1
