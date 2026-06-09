(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** SWRR PBT — Monolith-native long runner (M1e).

    The "long" tier of the locked PBT stack (QCheck2 quick + Monolith-native
    long).  Monolith drives input generation (coverage-guided when the binary
    is run under AFL; random otherwise) over the SAME stake-shape-family
    grammar and oracles as the QCheck2 quick harness ([test/swrr_pbt.ml]).
    Its job is to push the entry-configuration eq-class count to PLATEAU,
    especially into the adversarial cluster / ladder regimes, and to surface
    any oracle violation as a Monolith divergence.

    Monolith model (mirrors the staking [stateful_monolith_native] row): the
    reference is a [nop] returning [()]; the candidate builds one scenario via
    the grammar, records its eq-class, and runs every oracle — RAISING on any
    violation, which Monolith reports as a divergence.  A clean run shows zero
    divergences and the cumulative eq-class count.

    SCREEN-FIDELITY: every scenario drives the certified extraction
    [SwrrModel] via [Swrr_oracles]/[Swrr_generators]; never a reimplemented
    tick.

    Run (random mode):
      MONOLITH_BUDGET_S=30 dune exec \
        src/proto_alpha/lib_protocol/test/formal/swrr/test/bakeoff/\
swrr_monolith_native.exe
    Coverage-guided mode: build with AFL instrumentation and run under
    [afl-fuzz] (see apparatus docs/coverage.md). *)

open Monolith
module CP = Coverage_probe
module G = Swrr_generators
module O = Swrr_oracles

let ticks_cap = 6000

(* Wall-clock budget (random mode): Monolith's own [--timeout] only checks
   every 1000 scenarios, so we self-exit from the prologue. *)
let budget_s =
  match Sys.getenv_opt "MONOLITH_BUDGET_S" with
  | Some s -> ( try float_of_string s with _ -> 30.0)
  | None -> 30.0

let () =
  Sys.set_signal Sys.sigterm (Sys.Signal_handle (fun _ -> Stdlib.exit 0)) ;
  Sys.set_signal Sys.sigint (Sys.Signal_handle (fun _ -> Stdlib.exit 0))

(* ----------------------------------------------------------------- *)
(* One scenario: decode Monolith's ints into a family-grammar shape,  *)
(* build the entry, record the eq-class, run every oracle.            *)

let divergences = ref 0

let run_scenario fam a b c d carry_sel : unit =
  let open G in
  let sh =
    match fam mod 11 with
    | 0 -> homogeneous ~d:(1 + (a mod 12)) ~unit_:(1 + (b mod 20))
    | 1 ->
        one_larger_among_equals
          ~d:(2 + (a mod 9))
          ~base:(1 + (b mod 15))
          ~extra:(1 + (c mod 15))
    | 2 ->
        let ratios =
          List.nth [[1; 10; 100]; [1; 5; 25]; [1; 2; 4; 8]; [1; 7; 49]] (a mod 4)
        in
        geometric_clusters ~ratios ~mult:(1 + (b mod 4))
    | 3 -> power_law ~d:(2 + (a mod 5)) ~base:(1 + (b mod 5))
    | 4 ->
        all_distinct
          ~d:(2 + (a mod 7))
          ~start:(1 + (b mod 5))
          ~step:(1 + (c mod 5))
    | 5 -> near_cap ~m:(3 + (a mod 28)) ~filler_count:(b mod 7)
    | 6 ->
        over_cap
          ~whale:(10 + (a mod 51))
          ~n_small:(2 + (b mod 7))
          ~small:(1 + (c mod 4))
    | 7 ->
        varied_gcd
          ~base:
            (all_distinct
               ~d:(2 + (a mod 5))
               ~start:(1 + (b mod 4))
               ~step:(1 + (c mod 3)))
          ~factor:(2 + (d mod 5))
    | 8 ->
        (* Tier-4 row 1: 50+ delegates, power-law distribution (P1 bound). *)
        large_power_law ~d:(51 + (a mod 20)) ~scale:(20 + (b mod 61))
    | 9 ->
        (* Tier-4 row 2: bimodal — one ~49% whale, rest equal small (P3). *)
        let n_small = 48 + (a mod 21) in
        let small = 1 + (b mod 3) in
        bimodal ~whale:((n_small - 2) * small) ~n_small ~small
    | _ ->
        uniform_baseline
          ~stakes:
            (List.init (1 + (a mod 12)) (fun i -> 1 + ((b + (i * c)) mod 20)))
  in
  let regime = if carry_sel mod 3 = 0 then CP.Carried else CP.Clean in
  let entry, cfg = G.entry_of_shape ~ticks_cap sh regime in
  CP.observe_entry entry ~family:sh.family ~regime ;
  let o = O.check_all ~cfg ~regime ~ticks_cap entry in
  if o.violations <> [] then (
    incr divergences ;
    failwith
      (Printf.sprintf
         "ORACLE VIOLATION [%s]: %s"
         (CP.str_family sh.family)
         (String.concat
            " | "
            (List.map
               (fun (v : O.violation) -> v.oracle ^ ":" ^ v.detail)
               o.violations))))

let nop _ _ _ _ _ _ = ()

let declare_primitives () =
  declare
    "scenario"
    (lt 11 ^> lt 4096 ^> lt 4096 ^> lt 4096 ^> lt 4096 ^> lt 3 ^!> unit)
    nop
    run_scenario

(* ----------------------------------------------------------------- *)
(* Prologue (budget check + declare) and at_exit report.              *)

let scenario_count = ref 0

let start_time = Unix.gettimeofday ()

let prologue () =
  if Unix.gettimeofday () -. start_time > budget_s then Stdlib.exit 0 ;
  incr scenario_count ;
  declare_primitives ()

let report () =
  let elapsed = Unix.gettimeofday () -. start_time in
  let eq_classes = CP.eq_class_count () in
  let scen_per_s =
    if elapsed > 0.0 then float_of_int !scenario_count /. elapsed else 0.0
  in
  Printf.printf
    "{\"tool\":\"Monolith-native\",\"iter\":%d,\"time_s\":%.3f,\"scen_per_s\":%.2f,\"divergences\":%d,\"eq_classes\":%d}\n\
     %!"
    !scenario_count
    elapsed
    scen_per_s
    !divergences
    eq_classes

let () = at_exit report

let default_fuel = 30

let () = Monolith.main ~prologue default_fuel
