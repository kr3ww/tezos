(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Testing
    -------
    Component:    Protocol (SWRR) / formal spec — model-vs-proto differential (M1f)
    Invocation:   dune exec \
      src/proto_alpha/lib_protocol/test/formal/swrr/test/swrr_model_proto_diff.exe
    Subject:      The proto-coupled tier of the SWRR PBT layer.  For ONE
                  representative clean entry per entry-config eq-class (the same
                  family grammar + [Coverage_probe] tuple the QCheck2 / Monolith
                  tiers use), it runs BOTH:
                    - the certified extraction [SwrrModel.precompute_cycle], and
                    - the REAL [Swrr_sampler.select_bakers_at_cycle_end],
                  and asserts they agree on the TIE-BREAK-ROBUST quantities, not
                  on the selection sequence.

    Why tie-break-robust quantities only.  The proto realises the abstract ≺_𝒟
    tie-break as the iteration order through its in-flight credit list — an
    UNSPECIFIED internal oracle that mutates each tick (see [STATUS.md] Trust
    root + [METHODOLOGY.md] §"Tie-break discipline").  The extracted model uses
    a fixed lexicographic ≺.  So the two emit DIFFERENT selection SEQUENCES on
    ties, and comparing sequences would be a false divergence.  What both must
    agree on — and what the spec actually proves — are the tie-break-INVARIANT
    observables:
      (1) per-delegate WIN COUNTS over one full orbit period R = S0/gcd, which
          equal s_i/gcd on BOTH sides ([selected_count_exact_over_period]); and
      (2) the FINAL credit vector at R, which RETURNS to the entry (all 0 from a
          clean genesis: [orbit_returns_to_entry_reduced]).
    Equality of (1) and (2) across model and proto is the conformance claim;
    each is independent of the tie-break.

    Scope: CLEAN-genesis entries.  The proto resets SWRR credits to clean
    genesis at cycle entry ([reset_credit_for_deactivated_delegates]), and the
    two named invariants (win counts = s_i/gcd, return-to-0) are clean-entry
    facts.  The carried-credit regime is exercised by the pure-model tiers
    (swrr_pbt / swrr_monolith_native), whose oracles run on reachable carried
    states; it is out of this differential's proto scope by construction.

    Method (faithful, no tick reimplementation — SCREEN-FIDELITY):
      Reuses [swrr_proto_probe.ml]'s chain scaffolding: init a chain with SWRR
      enabled and [blocks_per_cycle] bumped to [r_blocks] (≥ any synthetic S0),
      harvest each bootstrap delegate's [Raw_context.consensus_pk], then per
      representative reset credits to clean genesis, call the real sampler with
      the synthetic [stakes_pk], read back [Storage.Stake.Selected_bakers], and
      reconstruct the per-tick credit orbit via the Nemkovych identity
      c_d(n) = n·s_d − k_d(n)·S0 (clean genesis), self-checked against proto's
      stored [SWRR_credit].  The win counts and final credits are read off the
      reconstruction; nothing recomputes a tick by hand. *)

open Protocol
open Tezos_alpha_test_helpers
module FA = Environment.FallbackArray
module SM = SwrrModel
module CP = Coverage_probe
module G = Swrr_generators

let wrap = Environment.wrap_tzresult

(* lift a protocol-env [tzresult Lwt.t] into the top-level [tzresult Lwt.t]. *)
let lift_proto (m : 'a Environment.Error_monad.tzresult Lwt.t) :
    'a tzresult Lwt.t =
  let open Lwt_syntax in
  let* r = m in
  Lwt.return (wrap r)

(* ---- constants: SWRR on, consensus quorum off, blocks_per_cycle bumped so one
   proto cycle covers a full SWRR period P = S0 for every synthetic entry. *)
let r_blocks = 400l

let probe_constants () =
  let c = Tezos_protocol_alpha_parameters.Default_parameters.constants_test in
  {
    c with
    swrr_new_baker_lottery_enable = true;
    consensus_threshold_size = 0;
    blocks_per_cycle = r_blocks;
  }

(* number of bootstrap delegates to harvest; bounds the max D of a rep.  60
   admits the Tier-4 multi-actor reps (50+ delegate power-law; ~49%-whale
   bimodal) at the proto layer. *)
let n_delegates = 60

(* leave headroom under [r_blocks] so the reduced period R = S0/gcd ≤ S0 always
   fits inside one proto cycle (needed to read counts over a full period). *)
let s0_max = 380

let rec gcd a b = if b = 0 then a else gcd b (a mod b)

let list_gcd = List.fold_left gcd 0

let s0_of = List.fold_left ( + ) 0

(* ============================================================= *)
(* Representative catalogue: one clean entry per eq-class         *)
(* ============================================================= *)

(* A deterministic catalogue spanning the same family grammar as the QCheck2 /
   Monolith tiers ([Swrr_generators]).  Parameters are chosen to land in as
   many distinct [Coverage_probe] eq-classes as the proto budget (S0 ≤ s0_max,
   D ≤ n_delegates) allows; the [representatives] filter then keeps the FIRST
   shape seen for each clean-entry eq-class tuple, so the differential runs once
   per class rather than once per shape. *)
let shape_catalogue () : G.shape list =
  let homog =
    List.concat_map
      (fun d -> List.map (fun u -> G.homogeneous ~d ~unit_:u) [1; 5])
      [1; 2; 3; 4; 6; 8; 11]
  in
  let one_larger =
    List.concat_map
      (fun d ->
        List.concat_map
          (fun base ->
            List.map
              (fun extra -> G.one_larger_among_equals ~d ~base ~extra)
              [1; 3])
          [2; 5])
      [2; 3; 5; 8]
  in
  let geom =
    List.concat_map
      (fun ratios ->
        List.map (fun mult -> G.geometric_clusters ~ratios ~mult) [1; 2; 3])
      [[1; 10; 100]; [1; 5; 25]; [1; 2; 4; 8]; [1; 7; 49]]
  in
  let power =
    List.concat_map
      (fun d -> List.map (fun base -> G.power_law ~d ~base) [1; 2])
      [2; 3; 4; 5]
  in
  let distinct =
    List.concat_map
      (fun d ->
        List.map (fun step -> G.all_distinct ~d ~start:1 ~step) [1; 2; 3])
      [2; 4; 6; 8]
  in
  let near =
    List.concat_map
      (fun m -> List.map (fun fc -> G.near_cap ~m ~filler_count:fc) [0; 3; 6])
      [3; 10; 30]
  in
  let over =
    List.concat_map
      (fun whale ->
        List.concat_map
          (fun n_small ->
            List.map (fun small -> G.over_cap ~whale ~n_small ~small) [1; 3])
          [2; 5])
      [10; 30; 60]
  in
  let vgcd =
    List.concat_map
      (fun factor ->
        List.map
          (fun step ->
            G.varied_gcd ~base:(G.all_distinct ~d:4 ~start:1 ~step) ~factor)
          [1; 2; 3])
      [2; 3; 6]
  in
  let uniform =
    List.map
      (fun stakes -> G.uniform_baseline ~stakes)
      [
        [1; 2; 3];
        [2; 3; 5; 7];
        [1; 1; 2; 3; 5];
        [4; 6; 9; 14; 21];
        [1; 1; 1; 1; 1; 1];
        [3; 3; 3; 1];
        [1; 1; 1; 8; 8; 8];
      ]
  in
  (* Tier-4 multi-actor reps (S0 ≤ s0_max, D ≤ n_delegates so the proto chain
     covers a full period): 50+ delegate power-law (row 1, P1 bound) and the
     ~49%-whale bimodal (row 2, P3 dispersion). *)
  let tier4 =
    [
      G.large_power_law ~d:55 ~scale:76;
      G.large_power_law ~d:60 ~scale:60;
      G.bimodal ~whale:49 ~n_small:51 ~small:1;
      G.bimodal ~whale:98 ~n_small:50 ~small:2;
    ]
  in
  homog @ one_larger @ geom @ power @ distinct @ near @ over @ vgcd @ uniform
  @ tier4

(* proto-feasible: positive, S0 within one cycle, D within the harvested set. *)
let feasible (sh : G.shape) : bool =
  let s0 = s0_of sh.stakes in
  let d = List.length sh.stakes in
  s0 > 0 && s0 <= s0_max && d >= 1 && d <= n_delegates

(* one representative per clean-entry eq-class (first wins). *)
let representatives () : G.shape list =
  let seen : (CP.probe_tuple, unit) Stdlib.Hashtbl.t =
    Stdlib.Hashtbl.create 256
  in
  List.filter
    (fun (sh : G.shape) ->
      if not (feasible sh) then false
      else
        let entry = G.mk_clean_entry sh.stakes in
        let tup = CP.classify entry ~family:sh.family ~regime:CP.Clean in
        if Stdlib.Hashtbl.mem seen tup then false
        else (
          Stdlib.Hashtbl.add seen tup () ;
          true))
    (shape_catalogue ())

(* ============================================================= *)
(* Model side: win counts + final credits over a full period      *)
(* ============================================================= *)

(* run the certified extraction on the clean entry over exactly one reduced
   period R = S0/gcd; return (R, win_counts indexed by id, final credit list). *)
let model_run (stakes : int list) : int * int array * int list =
  let entry = G.mk_clean_entry stakes in
  let d = List.length stakes in
  let s0 = s0_of stakes in
  let g = list_gcd stakes in
  let rr = if g = 0 then 0 else s0 / g in
  let cfg =
    SM.make_config ~order:SM.default_int_order ~r:(Z.of_int (max 1 rr)) ()
  in
  let selected, final = SM.precompute_cycle cfg entry in
  let counts = Array.make d 0 in
  List.iter
    (fun id -> if id >= 0 && id < d then counts.(id) <- counts.(id) + 1)
    selected ;
  let final_credits =
    List.map (fun (de : SM.delegate_state) -> Z.to_int de.d_credit) final
  in
  (rr, counts, final_credits)

(* ============================================================= *)
(* Divergence report                                              *)
(* ============================================================= *)

type report = {
  mutable reps : int;
  mutable wc_div : int;
      (* model vs proto per-delegate win-count over R differs *)
  mutable wc_vs_expected : int;
      (* either side's win count ≠ s_i/gcd (the proven exact count) *)
  mutable fc_div : int; (* model vs proto final credit at R differs *)
  mutable fc_nonzero : int;
      (* a final credit at R is not 0 (return-to-entry broken) *)
  mutable recon_mismatch : int;
      (* proto orbit reconstruction ≠ proto's stored SWRR_credit at cycle end *)
  mutable eq_classes : int;
  mutable first_witness : string option;
}

let fresh_report () =
  {
    reps = 0;
    wc_div = 0;
    wc_vs_expected = 0;
    fc_div = 0;
    fc_nonzero = 0;
    recon_mismatch = 0;
    eq_classes = 0;
    first_witness = None;
  }

let note_witness rep msg =
  if rep.first_witness = None then rep.first_witness <- Some msg

(* ============================================================= *)
(* The proto driver                                               *)
(* ============================================================= *)

let run (rep : report) =
  let open Lwt_result_syntax in
  let constants = probe_constants () in
  let* block, _contracts =
    Context.init_with_constants_n constants n_delegates
  in
  let constants = block.constants in
  let r = Int32.to_int constants.blocks_per_cycle in
  let* alpha_ctxt = Block.get_alpha_ctxt block in
  let raw_ctxt = Alpha_context.Internal_for_tests.to_raw alpha_ctxt in
  let*! known_pkhs =
    Storage.Delegates.fold
      raw_ctxt
      ~order:`Undefined
      ~init:[]
      ~f:(fun pkh acc -> Lwt.return (pkh :: acc))
  in
  let pkhs = Array.of_list known_pkhs in
  let n_real = Array.length pkhs in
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
  (* one proto call per representative; fresh cycle each time to avoid the
     [Selected_bakers] init-collision (same convention as swrr_proto_probe). *)
  let run_one (ctxt, cyc_off) (sh : G.shape) =
    let stakes = sh.stakes in
    let d = List.length stakes in
    let s = Array.of_list stakes in
    let s0 = s0_of stakes in
    let g = list_gcd stakes in
    let rr = s0 / g in
    let used_pkhs = Array.to_list (Array.sub pkhs 0 d) in
    let* ctxt =
      lift_proto
        (Swrr_sampler.reset_credit_for_deactivated_delegates ctxt used_pkhs)
    in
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
      | None -> Alcotest.failf "diff: Selected_bakers missing"
    in
    let wins =
      Array.init r (fun i ->
          let cpk : Raw_context.consensus_pk = FA.get selected i in
          pkh_to_idx cpk.delegate)
    in
    (* proto win counts over the FULL reduced period R (rr ≤ s0 ≤ r). *)
    let proto_counts = Array.make d 0 in
    for n = 0 to rr - 1 do
      let w = wins.(n) in
      if w >= 0 && w < d then proto_counts.(w) <- proto_counts.(w) + 1
    done ;
    (* proto final credit at tick R via Nemkovych (clean genesis):
       c_i(R) = R·s_i − k_i(R)·S0. *)
    let proto_final =
      Array.init d (fun i -> (rr * s.(i)) - (proto_counts.(i) * s0))
    in
    (* reconstruction self-check: c_i(r) at the cycle end must equal proto's
       stored SWRR_credit (guards the reconstruction). *)
    let k_r = Array.make d 0 in
    for n = 0 to r - 1 do
      let w = wins.(n) in
      if w >= 0 && w < d then k_r.(w) <- k_r.(w) + 1
    done ;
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
          let recon_c = (r * s.(i)) - (k_r.(i) * s0) in
          if not (Z.equal proto_c (Z.of_int recon_c)) then (
            rep.recon_mismatch <- rep.recon_mismatch + 1 ;
            note_witness
              rep
              (Printf.sprintf
                 "recon mismatch id=%d proto=%s recon=%d (stakes=[%s])"
                 i
                 (Z.to_string proto_c)
                 recon_c
                 (String.concat ";" (List.map string_of_int stakes)))) ;
          return ())
        ()
        (Stdlib.List.init d (fun i -> i))
    in
    (* model side on the same clean entry over the same reduced period. *)
    let rr_m, model_counts, model_final = model_run stakes in
    (* record eq-class coverage. *)
    let entry = G.mk_clean_entry stakes in
    CP.observe_entry entry ~family:sh.family ~regime:CP.Clean ;
    (* ---- the tie-break-robust assertions ---- *)
    if rr_m <> rr then
      note_witness
        rep
        (Printf.sprintf
           "period mismatch model R=%d proto R=%d (stakes=[%s])"
           rr_m
           rr
           (String.concat ";" (List.map string_of_int stakes))) ;
    for i = 0 to d - 1 do
      let expected = s.(i) / g in
      (* (1) win counts: both sides must equal s_i/gcd, hence each other. *)
      if model_counts.(i) <> expected || proto_counts.(i) <> expected then (
        rep.wc_vs_expected <- rep.wc_vs_expected + 1 ;
        note_witness
          rep
          (Printf.sprintf
             "win-count vs s/gcd: id=%d model=%d proto=%d expected=%d \
              (stakes=[%s])"
             i
             model_counts.(i)
             proto_counts.(i)
             expected
             (String.concat ";" (List.map string_of_int stakes)))) ;
      if model_counts.(i) <> proto_counts.(i) then (
        rep.wc_div <- rep.wc_div + 1 ;
        note_witness
          rep
          (Printf.sprintf
             "win-count divergence: id=%d model=%d proto=%d (stakes=[%s])"
             i
             model_counts.(i)
             proto_counts.(i)
             (String.concat ";" (List.map string_of_int stakes)))) ;
      (* (2) final credit at R: both return to 0, hence agree. *)
      let mf = Stdlib.List.nth model_final i in
      if mf <> 0 || proto_final.(i) <> 0 then (
        rep.fc_nonzero <- rep.fc_nonzero + 1 ;
        note_witness
          rep
          (Printf.sprintf
             "final-credit ≠ 0 at R: id=%d model=%d proto=%d (stakes=[%s])"
             i
             mf
             proto_final.(i)
             (String.concat ";" (List.map string_of_int stakes)))) ;
      if mf <> proto_final.(i) then (
        rep.fc_div <- rep.fc_div + 1 ;
        note_witness
          rep
          (Printf.sprintf
             "final-credit divergence: id=%d model=%d proto=%d (stakes=[%s])"
             i
             mf
             proto_final.(i)
             (String.concat ";" (List.map string_of_int stakes))))
    done ;
    rep.reps <- rep.reps + 1 ;
    return (ctxt, cyc_off + 1)
  in
  let reps_list = List.filter feasible (representatives ()) in
  let* (_ctxt : Raw_context.t), _ =
    List.fold_left_es run_one (raw_ctxt, 0) reps_list
  in
  rep.eq_classes <- CP.eq_class_count () ;
  ignore n_real ;
  return ()

(* ============================================================= *)
(* Runner                                                         *)
(* ============================================================= *)

let test_differential () =
  CP.reset () ;
  let rep = fresh_report () in
  match Lwt_main.run (run rep) with
  | Error err -> Alcotest.failf "diff error: %a" Error_monad.pp_print_trace err
  | Ok () ->
      Printf.printf
        "\n\
         [swrr-diff] representatives (1 per eq-class): %d  eq-classes: %d\n\
         [swrr-diff]   win-count divergences (model≠proto): %d\n\
         [swrr-diff]   win-count ≠ s_i/gcd (either side):   %d\n\
         [swrr-diff]   final-credit divergences:            %d\n\
         [swrr-diff]   final-credit ≠ 0 at R:               %d\n\
         [swrr-diff]   recon vs stored SWRR_credit:         %d\n"
        rep.reps
        rep.eq_classes
        rep.wc_div
        rep.wc_vs_expected
        rep.fc_div
        rep.fc_nonzero
        rep.recon_mismatch ;
      (match rep.first_witness with
      | Some w -> Printf.printf "[swrr-diff]   first witness: %s\n" w
      | None -> ()) ;
      Alcotest.(check bool)
        (Printf.sprintf "ran ≥1 representative (got %d)" rep.reps)
        true
        (rep.reps >= 1) ;
      Alcotest.(check int) "model vs proto win-count divergences" 0 rep.wc_div ;
      Alcotest.(check int)
        "win counts equal s_i/gcd on both sides"
        0
        rep.wc_vs_expected ;
      Alcotest.(check int)
        "model vs proto final-credit divergences"
        0
        rep.fc_div ;
      Alcotest.(check int) "final credits return to 0 at R" 0 rep.fc_nonzero ;
      Alcotest.(check int)
        "proto orbit reconstruction matches stored SWRR_credit"
        0
        rep.recon_mismatch

let () =
  Alcotest.run
    "swrr-model-proto-diff"
    [
      ( "differential",
        [
          Alcotest.test_case
            "model≡proto on tie-break-robust quantities"
            `Quick
            test_differential;
        ] );
    ]
