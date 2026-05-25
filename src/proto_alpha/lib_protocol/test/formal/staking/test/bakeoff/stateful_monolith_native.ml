(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Level B bake-off — Monolith generator-native driver (random mode).

    Uses Monolith's typed-primitive [declare] API + [Monolith.main]
    to drive the staking ValidationMachine conformance workload
    with Monolith's own [Gen]-based generators.  This closes the
    fairness gap noted before this driver landed: the existing
    [stateful_monolith.exe] row labelled "Monolith-tag" used stdlib
    [Random.int] under the hood, not Monolith's PRNG.

    Design contraints:

    1. [Gen] primitives are usable ONLY inside [Monolith.main]'s
       Engine loop — [Gen.with_source] is not exposed in
       [Monolith.mli].  So we must accept Monolith's iteration
       shape: declare primitives, let the engine sample from them.

    2. Monolith's primitive-equality model expects a reference and
       a candidate; on our stateful conformance workload there is
       no clean ref/candidate split (ValidationMachine.run wraps
       both spec and proto, doing the lockstep internally).  We
       use an asymmetric pattern: ref = [no-op returning ()],
       candidate = [apply_step_silently] (advances the shared
       harness state, swallowing ALL errors — both tzresult Error
       and Stdlib exceptions from check_projection).

    Errors are swallowed deliberately, NOT raised: in random mode
    we measure generator coverage (eq_classes via Coverage_probe),
    not Finding-detection signal.  The other random matrix rows
    (bam / qcheck / monolith-tag) ALSO swallow scenario failures
    inside [Bakeoff_stateful.run_scenario] and report
    [divergences = 0] for the same reason — that's the matrix's
    fair-comparison convention.  Real Finding-class divergence
    detection lives in the AFL rows.

    The matrix-extension policy is to slot this driver into the
    matrix as a "Monolith-native" row alongside the existing
    "monolith-tag" (Random) and "monolith-afl-*" (AFL) rows, so
    Monolith is represented in 3 distinct configurations.

    Step alphabet matches [Bakeoff_stateful.decode_step]'s set
    (6 constructors: SelfStake, ExternalStake idx=0, SelfUnstake,
    ExternalUnstake idx=0, TickCycle, Finalize) so the eq_classes
    metric is comparable to the existing random rows. *)

open Monolith
module P = Staking_machine
module BS = Bakeoff_stateful

(* Budget is read from MONOLITH_BUDGET_S env var (float seconds).  We
   check elapsed time in [prologue] and exit explicitly when over
   budget — bypassing Monolith's own [--timeout] which only checks
   every granularity = 1000 scenarios and so fires far too late for
   matrix runs (each scenario does P.build → ~200 ms → 1000 scenarios
   = ~200 s).  Default budget is 60s for ad-hoc local runs. *)
let budget_s =
  match Sys.getenv_opt "MONOLITH_BUDGET_S" with
  | Some s -> ( try float_of_string s with _ -> 60.0)
  | None -> 60.0

(* Lwt installs its own signal handlers via Lwt_unix.on_signal when
   Lwt_main.run is invoked.  After Lwt_main.run completes those
   handlers remain registered but the Lwt event loop is no longer
   running, so signals get queued indefinitely and SIGTERM (sent by
   our scripts' [timeout N] wrapper) becomes a no-op.  Override
   explicitly so an external SIGTERM still terminates this binary
   with at_exit handlers running (the report function in particular).

   Registered BEFORE [Monolith.main] / [init()] / any Lwt setup, so
   our handler wins.  Stdlib.exit triggers at_exit handlers in
   reverse-registration order. *)
let () =
  Sys.set_signal
    Sys.sigterm
    (Sys.Signal_handle (fun _ -> Stdlib.exit 0)) ;
  Sys.set_signal
    Sys.sigint
    (Sys.Signal_handle (fun _ -> Stdlib.exit 0))

(* ----------------------------------------------------------------- *)
(* Harness state — process-local, reset per scenario via [prologue]. *)

type harness_state = {
  env : P.env;
  mutable blk : Block.t;
  mutable sigma : StakingModel.network_state;
}

let state : harness_state option ref = ref None

let init () =
  match Lwt_main.run (P.build BS.fixed_specs) with
  | Ok (blk0, sigma0, env0) ->
      state := Some {env = env0; blk = blk0; sigma = sigma0}
  | Error _ -> Stdlib.failwith "stateful_monolith_native: init failed"

(* ----------------------------------------------------------------- *)
(* Silent step applier — swallows BOTH tzresult Error AND any OCaml
   exception thrown by [check_projection] / [check_model_wf] inside
   ValidationMachine.apply_step.  Without total swallowing, Monolith's
   [^!>] would catch exceptions and surface them as candidate
   divergence — which would defeat the asymmetric ref/candidate
   pattern's invariant that "both sides return Ok ()". *)

let apply_step_silently step =
  match !state with
  | None -> ()
  | Some s -> (
      try
        match
          Lwt_main.run (P.ValidationMachine.run s.env [step] (s.blk, s.sigma))
        with
        | Ok (blk', sigma') ->
            s.blk <- blk' ;
            s.sigma <- sigma'
        | Error _ -> ()
      with _ -> ())

(* ----------------------------------------------------------------- *)
(* Primitive declarations — 6-op alphabet, matches Bakeoff_stateful.
   [decode_step]'s set so eq_classes is comparable to bam / qcheck /
   monolith-tag random rows. *)

let amount_spec = lt 500_000_000

let nop _ = ()

let declare_primitives () =
  declare "self_stake" (amount_spec ^!> unit)
    nop
    (fun amount -> apply_step_silently (P.SelfStake (max 1 amount))) ;

  declare "external_stake" (amount_spec ^!> unit)
    nop
    (fun amount -> apply_step_silently (P.ExternalStake (0, max 1 amount))) ;

  declare "self_unstake" (amount_spec ^!> unit)
    nop
    (fun amount -> apply_step_silently (P.SelfUnstake (max 1 amount))) ;

  declare "external_unstake" (amount_spec ^!> unit)
    nop
    (fun amount -> apply_step_silently (P.ExternalUnstake (0, max 1 amount))) ;

  declare "tick_cycle" (unit ^!> unit)
    nop
    (fun () -> apply_step_silently P.TickCycle) ;

  declare "finalize" (unit ^!> unit)
    nop
    (fun () -> apply_step_silently P.Finalize)

(* ----------------------------------------------------------------- *)
(* Scenario counter + at_exit reporter — Monolith's Engine doesn't
   expose its internal iteration count to user code, so we count
   prologue invocations (= one per scenario reset).  Report JSON
   shape matches Bakeoff_stateful.run_budget's so the matrix
   analyzer can ingest it uniformly. *)

let scenario_count = ref 0

let start_time = Unix.gettimeofday ()

let prologue () =
  let elapsed = Unix.gettimeofday () -. start_time in
  if elapsed > budget_s then (
    (* Explicit graceful exit — bypasses Monolith's granularity-1000
       timeout check that fires far too late on our slow scenarios.
       [Stdlib.exit 0] runs at_exit handlers, including [report]. *)
    Stdlib.exit 0) ;
  Coverage_probe.force_enable () ;
  init () ;
  incr scenario_count ;
  declare_primitives ()

let report () =
  let elapsed = Unix.gettimeofday () -. start_time in
  let eq_classes = Coverage_probe.distinct_classes () in
  let scen_per_s =
    if elapsed > 0.0 then float_of_int !scenario_count /. elapsed else 0.0
  in
  Printf.printf
    "{\"tool\":\"Monolith-native\",\"iter\":%d,\"time_s\":%.3f,\"scen_per_s\":%.2f,\"divergences\":0,\"eq_classes\":%d,\"step_budget\":50}\n%!"
    !scenario_count
    elapsed
    scen_per_s
    eq_classes

let () = at_exit report

(* Fuel = per-scenario operation count.  Matches matrix
   [step_budget = 50].  Monolith.main also accepts [--fuel N] on the
   command line.  Random mode (no source file): runs until [--timeout
   T] elapses, then [exit].  Our [at_exit] handler emits the result
   JSON before exit completes. *)

let default_fuel = 50

let () = Monolith.main ~prologue default_fuel
