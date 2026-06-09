(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Protocol (SWRR) / formal spec — property-based testing (M1)
    Invocation:   dune exec \
      src/proto_alpha/lib_protocol/test/formal/swrr/test/swrr_pbt.exe
    Subject:      QCheck2 "quick" PBT layer for SWRR.  A GRAMMAR of stake-shape
                  families (Swrr_generators) feeds the certified extraction
                  (SwrrModel) and is checked against the proven-invariant +
                  metamorphic oracles (Swrr_oracles).  Entry-configuration
                  eq-class coverage is recorded by Coverage_probe.

    SCREEN-FIDELITY: every scenario drives [SwrrModel.tick]/[precompute_cycle]
    (the extracted Rocq spec), NEVER a reimplemented tick.  This executable is
    the CI-fast tier; the coverage-guided Monolith-native long runner (M1e) and
    the model-vs-proto differential (M1f) are separate. *)

module SM = SwrrModel
module CP = Coverage_probe
module G = Swrr_generators
module O = Swrr_oracles

(* The orbit period R = S0/gcd bounds the expensive (return-to-entry,
   tie-break) oracles; with the small stakes the generators emit, R stays
   well under this cap, but the cap guards against a pathological draw. *)
let ticks_cap = 6000

type scenario = {
  entry : SM.state;
  family : CP.stake_shape_family;
  regime : CP.entry_credit_regime;
  cfg : SM.config;
}

let make_scenario (sh : G.shape) (regime : CP.entry_credit_regime) : scenario =
  let entry, cfg = G.entry_of_shape ~ticks_cap sh regime in
  {entry; family = sh.family; regime; cfg}

(* ============================================================= *)
(* Generators (QCheck2.Gen over the family grammar)              *)
(* ============================================================= *)

let gen_shape : G.shape QCheck2.Gen.t =
  let open QCheck2.Gen in
  oneof
    [
      (let* d = int_range 1 12 in
       let+ u = int_range 1 20 in
       G.homogeneous ~d ~unit_:u);
      (let* d = int_range 2 10 in
       let* base = int_range 1 15 in
       let+ extra = int_range 1 15 in
       G.one_larger_among_equals ~d ~base ~extra);
      (let* ratios =
         oneofl [[1; 10; 100]; [1; 5; 25]; [1; 2; 4; 8]; [1; 7; 49]]
       in
       let+ mult = int_range 1 4 in
       G.geometric_clusters ~ratios ~mult);
      (let* d = int_range 2 6 in
       let+ base = int_range 1 5 in
       G.power_law ~d ~base);
      (let* d = int_range 2 8 in
       let* start = int_range 1 5 in
       let+ step = int_range 1 5 in
       G.all_distinct ~d ~start ~step);
      (let* m = int_range 3 30 in
       let+ filler_count = int_range 0 6 in
       G.near_cap ~m ~filler_count);
      (let* whale = int_range 10 60 in
       let* n_small = int_range 2 8 in
       let+ small = int_range 1 4 in
       G.over_cap ~whale ~n_small ~small);
      (let* d = int_range 2 6 in
       let* start = int_range 1 4 in
       let* step = int_range 1 3 in
       let+ factor = int_range 2 6 in
       G.varied_gcd ~base:(G.all_distinct ~d ~start ~step) ~factor);
      (let+ stakes = list_size (int_range 1 12) (int_range 1 20) in
       G.uniform_baseline ~stakes);
      (* Tier-4 row 1: 50+ delegates, power-law distribution (P1 bound). *)
      (let* d = int_range 51 70 in
       let+ scale = int_range 20 80 in
       G.large_power_law ~d ~scale);
      (* Tier-4 row 2: bimodal — one ~49% whale, rest equal small (P3). *)
      (let* n_small = int_range 48 68 in
       let+ small = int_range 1 3 in
       G.bimodal ~whale:((n_small - 2) * small) ~n_small ~small);
    ]

let gen_regime : CP.entry_credit_regime QCheck2.Gen.t =
  QCheck2.Gen.frequency
    [(2, QCheck2.Gen.return CP.Clean); (1, QCheck2.Gen.return CP.Carried)]

let gen_scenario : scenario QCheck2.Gen.t =
  let open QCheck2.Gen in
  let* sh = gen_shape in
  let+ regime = gen_regime in
  make_scenario sh regime

(* ============================================================= *)
(* Printing                                                      *)
(* ============================================================= *)

let pp_scenario (s : scenario) : string =
  let stakes =
    String.concat
      ";"
      (List.map (fun (d : SM.delegate_state) -> Z.to_string d.d_stake) s.entry)
  in
  let credits =
    String.concat
      ";"
      (List.map (fun (d : SM.delegate_state) -> Z.to_string d.d_credit) s.entry)
  in
  Printf.sprintf
    "family=%s D=%d S0=%s [%s] credits=[%s] %s"
    (CP.str_family s.family)
    (List.length s.entry)
    (Z.to_string (SM.total_stake s.entry))
    stakes
    credits
    (CP.str_regime s.regime)

let pp_outcome (o : O.outcome) : string =
  String.concat
    " | "
    (List.map
       (fun (v : O.violation) -> v.oracle ^ ": " ^ v.detail)
       o.violations)

(* ============================================================= *)
(* The QCheck2 property: all oracles pass on every scenario      *)
(* ============================================================= *)

let test_oracles =
  QCheck2.Test.make
    ~name:"swrr_oracles_hold"
    ~count:3000
    ~print:pp_scenario
    gen_scenario
    (fun s ->
      CP.observe_entry s.entry ~family:s.family ~regime:s.regime ;
      let o = O.check_all ~cfg:s.cfg ~regime:s.regime ~ticks_cap s.entry in
      if o.violations = [] then true
      else QCheck2.Test.fail_reportf "VIOLATIONS: %s" (pp_outcome o))

(* ============================================================= *)
(* Deterministic eq-class coverage case (stable count for CI)    *)
(* ============================================================= *)

let coverage_case () =
  CP.reset () ;
  let rand = Random.State.make [|0x5; 0x12B; 0xACE|] in
  let skipped = Hashtbl.create 16 in
  let total_viol = ref 0 in
  for _ = 1 to 6000 do
    let s = QCheck2.Gen.generate1 ~rand gen_scenario in
    CP.observe_entry s.entry ~family:s.family ~regime:s.regime ;
    let o = O.check_all ~cfg:s.cfg ~regime:s.regime ~ticks_cap s.entry in
    total_viol := !total_viol + List.length o.violations ;
    List.iter
      (fun reason ->
        Hashtbl.replace
          skipped
          reason
          (1 + try Hashtbl.find skipped reason with Not_found -> 0))
      o.skipped
  done ;
  let n = CP.eq_class_count () in
  let dump =
    Filename.concat (Filename.get_temp_dir_name ()) "swrr_eqclasses.txt"
  in
  CP.dump_eq_classes dump ;
  Printf.printf "\n[swrr-pbt] eq-classes covered: %d (dump: %s)\n" n dump ;
  Printf.printf "[swrr-pbt] oracle violations: %d\n" !total_viol ;
  Hashtbl.iter
    (fun reason c -> Printf.printf "[swrr-pbt] skipped %dx: %s\n" c reason)
    skipped ;
  Alcotest.(check int) "no oracle violations over 6000 scenarios" 0 !total_viol ;
  Alcotest.(check bool)
    (Printf.sprintf "eq-class floor (got %d)" n)
    true
    (n >= 15)

(* ============================================================= *)
(* Runner                                                        *)
(* ============================================================= *)

let () =
  Alcotest.run
    "swrr-pbt"
    [
      ("oracles", [QCheck_alcotest.to_alcotest test_oracles]);
      ("coverage", [Alcotest.test_case "eq-class coverage" `Quick coverage_case]);
    ]
