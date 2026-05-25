(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Shared harness for the Level B (stateful) bake-off.

    Each of the 4 PBT drivers (QCheck2, Monolith, Crowbar, bam) feeds
    this runner with a stream of scenarios shaped as
    [(specs, int list)] where each int codes a step type with its
    parameter.

    Property tested: [ValidationMachine.run] succeeds (= extracted
    model stays in lockstep with proto_alpha on every projection) over
    the generated scenario.

    Metrics produced per run:
    - scenarios completed
    - wall-clock elapsed
    - divergences (scenarios where ValidationMachine.run returned Error)
    - distinct equivalence classes reached (via Coverage_probe)

    The coverage probe is opt-in via [STAKING_DOMAIN_PROBE]; we set it
    internally here so the bake-off always captures domain-space
    coverage. *)

module P = Staking_machine

(** Scenario sampler — records up to [sample_cap] scenarios as
    [(codes, decoded_step_names)] pairs, flushed to
    [SCENARIOS_SAMPLE_FILE] at exit.  Used by the 1 h bakeoff
    (BENCHMARK_POLICY.md) to provide 4 worked examples per tool. *)
let sample_cap = 4

let sample_buf : (int * (int * int) list * string list) list ref = ref []

let step_to_string : P.step -> string = function
  | P.SelfStake a -> Printf.sprintf "SelfStake %d" a
  | P.ExternalStake (i, a) -> Printf.sprintf "ExternalStake(%d,%d)" i a
  | P.SelfUnstake a -> Printf.sprintf "SelfUnstake %d" a
  | P.ExternalUnstake (i, a) -> Printf.sprintf "ExternalUnstake(%d,%d)" i a
  | P.TickCycle -> "TickCycle"
  | P.Finalize -> "Finalize"
  | P.DenounceCurrent -> "DenounceCurrent"
  | P.Denounce c -> Printf.sprintf "Denounce %d" c
  | P.DenounceAttestation (m, n) ->
      Printf.sprintf "DenounceAttestation(%d,%d)" m n
  | P.Reactivate -> "Reactivate"
  | P.ChangeDelegate i -> Printf.sprintf "ChangeDelegate %d" i
  | P.SetDelegate (i, _) -> Printf.sprintf "SetDelegate %d" i

let flush_sample_file () =
  match Sys.getenv_opt "SCENARIOS_SAMPLE_FILE" with
  | None | Some "" -> ()
  | Some path ->
      let oc = open_out path in
      Printf.fprintf oc "{\n  \"scenarios\": [\n" ;
      List.iteri
        (fun i (idx, codes, step_strs) ->
          let codes_json =
            codes
            |> List.map (fun (c, p) -> Printf.sprintf "[%d,%d]" c p)
            |> String.concat ","
          in
          let steps_json =
            step_strs
            |> List.map (fun s -> Printf.sprintf "%S" s)
            |> String.concat ","
          in
          Printf.fprintf
            oc
            "    {\"iter_idx\":%d, \"codes\":[%s], \"steps\":[%s]}%s\n"
            idx
            codes_json
            steps_json
            (if i = List.length !sample_buf - 1 then "" else ","))
        !sample_buf ;
      Printf.fprintf oc "  ]\n}\n" ;
      close_out oc

let record_scenario ~idx ~codes ~decode =
  if List.length !sample_buf < sample_cap then (
    let steps = List.map decode codes in
    let step_strs = List.map step_to_string steps in
    sample_buf := !sample_buf @ [(idx, codes, step_strs)] ;
    (* Eager flush once the buffer fills — AFL persistent mode may
       SIGKILL the target so at_exit cannot be relied upon. *)
    if List.length !sample_buf >= sample_cap then
      try flush_sample_file () with _ -> ())

let () = at_exit flush_sample_file

(** Running extremes — updated per-scenario by [run_budget].  At exit,
    flushed to [SCENARIO_EXTREMES_FILE] as JSON.  AFL drivers (one
    scenario per process) write nothing here and rely on post-run
    corpus replay to compute extremes. *)
type extreme = {
  idx : int;
  length : int;
  duration_us : int;
  codes : (int * int) list;
  steps : string list;
}

let longest : extreme option ref = ref None

let slowest : extreme option ref = ref None

let update_extremes ~idx ~codes ~decode ~duration_us =
  let length = List.length codes in
  let steps = List.map decode codes |> List.map step_to_string in
  let e = {idx; length; duration_us; codes; steps} in
  (match !longest with
  | None -> longest := Some e
  | Some l when l.length < length -> longest := Some e
  | _ -> ()) ;
  match !slowest with
  | None -> slowest := Some e
  | Some s when s.duration_us < duration_us -> slowest := Some e
  | _ -> ()

let flush_extremes_file () =
  match Sys.getenv_opt "SCENARIO_EXTREMES_FILE" with
  | None | Some "" -> ()
  | Some path -> (
      try
        let oc = open_out path in
        let emit tag = function
          | None -> Printf.fprintf oc "  \"%s\": null" tag
          | Some e ->
              let codes_json =
                e.codes
                |> List.map (fun (c, p) -> Printf.sprintf "[%d,%d]" c p)
                |> String.concat ","
              in
              let steps_json =
                e.steps
                |> List.map (fun s -> Printf.sprintf "%S" s)
                |> String.concat ","
              in
              Printf.fprintf
                oc
                "  \"%s\": {\"iter_idx\":%d,\"length\":%d,\"duration_us\":%d,\"codes\":[%s],\"steps\":[%s]}"
                tag
                e.idx
                e.length
                e.duration_us
                codes_json
                steps_json
        in
        Printf.fprintf oc "{\n" ;
        emit "longest" !longest ;
        Printf.fprintf oc ",\n" ;
        emit "slowest" !slowest ;
        Printf.fprintf oc "\n}\n" ;
        close_out oc
      with _ -> ())

let () = at_exit flush_extremes_file

(** Decode an int ∈ [0, 5] into a step type, using [n] as its
    parameter when applicable.  6 step codes cover the validation
    workload (SelfStake/ExternalStake/SelfUnstake/ExternalUnstake/
    TickCycle/Finalize).  Denounce and ChangeDelegate 0 are omitted
    because Denounce requires a live misbehaviour cycle and
    ChangeDelegate 0 is symbolic-only. *)
let decode_step (code, param) : P.step =
  let amount = max 1 (abs param mod 500_000_000) in
  match code mod 6 with
  | 0 -> P.SelfStake amount
  | 1 -> P.ExternalStake (0, amount)
  | 2 -> P.SelfUnstake amount
  | 3 -> P.ExternalUnstake (0, amount)
  | 4 -> P.TickCycle
  | _ -> P.Finalize

(** [decode_step_c1]: 7-way decoder used by the C.1 pdb100 variant.
    Adds [DenounceCurrent] for [code mod 7 == 6]; at p_db = 100 a
    single Denounce drops [stk_staked_frozen] to zero, enabling the
    fully-slashed edge tuple to be reached within a 15-step random
    walk. *)
let decode_step_c1 (code, param) : P.step =
  let amount = max 1 (abs param mod 500_000_000) in
  match code mod 7 with
  | 0 -> P.SelfStake amount
  | 1 -> P.ExternalStake (0, amount)
  | 2 -> P.SelfUnstake amount
  | 3 -> P.ExternalUnstake (0, amount)
  | 4 -> P.TickCycle
  | 5 -> P.Finalize
  | _ -> P.DenounceCurrent

(** [decode_step_c2]: 10-way decoder used by the C.2 cycle-boundary
    variant.  Same ops as C.1 but with TickCycle weight tripled
    (codes 6–8) so the cycle_phase dimension of the coverage probe
    actually advances within a 15-step scenario.  Baseline C.1 at
    TickCycle=1/7 yields ~2 ticks per scenario (cycle_phase rarely
    moves); C.2 at TickCycle=3/10 yields ~4.5 ticks → cycle_phase
    transitions become reachable.  Stake-then-tick is now a common
    accidental prefix, exercising stake-near-cycle-boundary tuples
    (S10/S11 domain signatures) as a random-walk event rather than
    a hand-crafted regression. *)
let decode_step_c2 (code, param) : P.step =
  let amount = max 1 (abs param mod 500_000_000) in
  match code mod 10 with
  | 0 -> P.SelfStake amount
  | 1 -> P.ExternalStake (0, amount)
  | 2 -> P.SelfUnstake amount
  | 3 -> P.ExternalUnstake (0, amount)
  | 4 -> P.Finalize
  | 5 -> P.DenounceCurrent
  | _ -> P.TickCycle (* codes 6, 7, 8, 9 all tick *)

(** [decode_step_multi]: 12-way decoder used by the multi-staker C
    variant (post-A.3 Tier-2 coverage reach).  Target edge tuple:
    [ledger] has ≥ 2 distinct stakers with non-zero share balance
    simultaneously.  The baseline/C.1/C.2 decoders hardcode
    staker index 0; this one occasionally picks idx 1 or 2.

    Index bias (70 % idx=0 / 20 % idx=1 / 10 % idx=2):
    staker 0 is pre-registered at [build()] so most ops succeed;
    the occasional idx=1/2 scenarios exercise the multi-staker
    ledger via [SetDelegate idx] → [ExternalStake (idx, _)]
    accidentally appearing in that order.  A heavier idx=1/2
    bias (e.g. uniform) produces ~99 % divergence rate because
    most random sequences emit ExternalStake on an un-registered
    staker before the paired SetDelegate. *)
let decode_step_multi (code, param) : P.step =
  let amount = max 1 (abs param mod 500_000_000) in
  let idx =
    let h = ((abs param * 2654435761) lsr 24) mod 10 in
    if h < 7 then 0
    else if h < 9 then min 1 (P.n_stakers - 1)
    else min 2 (P.n_stakers - 1)
  in
  match code mod 12 with
  | 0 -> P.SelfStake amount
  | 1 -> P.ExternalStake (idx, amount)
  | 2 -> P.ExternalStake (idx, amount)
  | 3 -> P.SelfUnstake amount
  | 4 -> P.ExternalUnstake (idx, amount)
  | 5 -> P.TickCycle
  | 6 -> P.TickCycle
  | 7 -> P.Finalize
  | 8 -> P.DenounceCurrent
  | 9 -> P.ChangeDelegate idx
  | 10 -> P.SetDelegate (idx, 0)
  | _ -> P.SetDelegate (idx, 0)

(** Run one scenario: build a fresh 2-baker setup, run the decoded
    step list through [ValidationMachine].  Returns [true] on success
    (model/proto lockstep held), [false] on any error or exception. *)
let run_scenario ?params ?test_constants ?(decode = decode_step)
    (specs : P.specs) (codes : (int * int) list) : bool =
  let steps = List.map decode codes in
  try
    let result =
      Lwt_main.run
        (let open Lwt_result_syntax in
         let* blk0, sigma0, env = P.build ?params ?test_constants specs in
         let* _ = P.ValidationMachine.run env steps (blk0, sigma0) in
         return ())
    in
    match result with Ok () -> true | Error _ -> false
  with _ ->
    (* [SymbolicMachine.apply_step] raises [Failure] when a transition
         returns None (e.g., DenounceCurrent on a forbidden baker).
         Treat these as scenario-level divergences — the random walk
         picked an illegal sequence; we just count it and continue. *)
    false

(** Fixed specs for all bake-off scenarios — keeps the 2-baker setup
    deterministic and budget-predictable.  Randomness is concentrated
    in the step sequence. *)
let fixed_specs : P.specs =
  {baker_self_stake = 500_000_000; staker_amount = 200_000_000}

type result = {
  tool : string;
  iter : int;
  time_s : float;
  scen_per_s : float;
  divergences : int;
  eq_classes : int;
  step_budget : int;
}

(** Main loop: drive scenarios for [~budget_s] wall-clock seconds.
    [next_codes] is the tool-specific generator: called once per
    scenario to produce a fresh list of [(step_code, step_param)]
    pairs of length [step_budget].  Side-effectful return counts and
    eq-classes via [Coverage_probe]. *)
let run_budget ?params ?test_constants ?(decode = decode_step) ~tool ~budget_s
    ~step_budget ~next_codes () =
  let start = Unix.gettimeofday () in
  let iter = ref 0 in
  let divergences = ref 0 in
  while Unix.gettimeofday () -. start < budget_s do
    let codes = next_codes step_budget in
    (* Record first [sample_cap] scenarios. *)
    record_scenario ~idx:!iter ~codes ~decode ;
    let t0 = Unix.gettimeofday () in
    let success =
      run_scenario ?params ?test_constants ~decode fixed_specs codes
    in
    let duration_us =
      int_of_float ((Unix.gettimeofday () -. t0) *. 1_000_000.)
    in
    update_extremes ~idx:!iter ~codes ~decode ~duration_us ;
    if not success then incr divergences ;
    incr iter
  done ;
  let elapsed = Unix.gettimeofday () -. start in
  let eq_classes = Coverage_probe.distinct_classes () in
  let r =
    {
      tool;
      iter = !iter;
      time_s = elapsed;
      scen_per_s = float_of_int !iter /. elapsed;
      divergences = !divergences;
      eq_classes;
      step_budget;
    }
  in
  Printf.printf
    "{\"tool\":%S,\"iter\":%d,\"time_s\":%.3f,\"scen_per_s\":%.2f,\"divergences\":%d,\"eq_classes\":%d,\"step_budget\":%d}\n"
    r.tool
    r.iter
    r.time_s
    r.scen_per_s
    r.divergences
    r.eq_classes
    r.step_budget ;
  r

let () = Unix.putenv "STAKING_DOMAIN_PROBE" "1" (* enable probe *)
