(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Level B bake-off — Monolith driver, AFL-coverage-guided variant.

    Same property as [stateful_monolith.ml] (ValidationMachine
    conformance) but the step codes for each scenario are derived from
    the fuzz input bytes fed by [afl-fuzz] rather than from
    [Random.int].  This makes Monolith's coverage-guidance actually
    active: AFL mutates the input bytes based on the branch coverage
    observed in the extracted model + proto_alpha arithmetic.

    Build: standard dune; [afl-persistent] is linked automatically.
    Run (macOS):
      1. [sudo afl-system-config]     # one-time, per boot
      2. Create seed corpus:
         [mkdir -p /tmp/afl_seeds /tmp/afl_findings]
         [dd if=/dev/urandom of=/tmp/afl_seeds/s1 bs=250 count=1]
      3. [afl-fuzz -i /tmp/afl_seeds -o /tmp/afl_findings -- \
           stateful_monolith_afl.exe]

    Protocol: [AflPersistent.run] sets up the fork-server; inside we
    read [step_budget × 5] bytes from stdin (1 byte code + 4 bytes
    param per step), decode to step codes, run the scenario. *)

let () = Coverage_probe.force_enable ()

let step_budget = 50

(* Each step: 1 byte step_code + 4 bytes param, little-endian. *)
let bytes_per_step = 5

let bytes_per_scenario = step_budget * bytes_per_step

let iteration_count = ref 0

let divergences = ref 0

let start_time = Unix.gettimeofday ()

(** Read one scenario's worth of fuzz input from stdin.  Returns
    [None] on EOF (AFL shutting down). *)
let read_scenario () =
  let buf = Bytes.create bytes_per_scenario in
  try
    really_input stdin buf 0 bytes_per_scenario ;
    Some buf
  with End_of_file -> None

(** Decode a byte buffer into [(code, param)] pairs.  The mod/bias
    on [code] and [param] is handled by [Bakeoff_stateful.decode_step]
    downstream. *)
let decode_bytes bytes =
  let n = Bytes.length bytes / bytes_per_step in
  let rec loop acc i =
    if i >= n then List.rev acc
    else
      let code = Char.code (Bytes.get bytes (i * bytes_per_step)) in
      let b0 = Char.code (Bytes.get bytes ((i * bytes_per_step) + 1)) in
      let b1 = Char.code (Bytes.get bytes ((i * bytes_per_step) + 2)) in
      let b2 = Char.code (Bytes.get bytes ((i * bytes_per_step) + 3)) in
      let b3 = Char.code (Bytes.get bytes ((i * bytes_per_step) + 4)) in
      let param = (b0 lsl 24) lor (b1 lsl 16) lor (b2 lsl 8) lor b3 in
      loop ((code, param) :: acc) (i + 1)
  in
  loop [] 0

(** At-exit summary — written to stderr so afl-fuzz doesn't confuse
    it with stdout input. *)
let () =
  at_exit (fun () ->
      let elapsed = Unix.gettimeofday () -. start_time in
      let eq_classes = Coverage_probe.distinct_classes () in
      Printf.eprintf
        "{\"tool\":\"Monolith-AFL\",\"iter\":%d,\"time_s\":%.3f,\"scen_per_s\":%.2f,\"divergences\":%d,\"eq_classes\":%d,\"step_budget\":%d}\n"
        !iteration_count
        elapsed
        (float_of_int !iteration_count /. elapsed)
        !divergences
        eq_classes
        step_budget)

(* Session 29 (2026-04-24): multiple interventions tried to stabilise
   AFL at Level B.  All failed — detailed findings in BENCHMARKS.md
   §"AFL at Level B investigation".  Reverted to the simple driver.
   - Harness seeding (session 28): fixed domain-probe determinism,
     did NOT lift AFL's ~49% ceiling.
   - LD_PRELOAD urandom+getrandom shim: 2 ld.so calls bypass it
     (glibc ≥2.34 reads entropy before LD_PRELOAD loads).  Made
     stability WORSE (0.1%) because deterministic bytes cascaded
     into crypto libs non-isomorphically.
   - Warmup + Gc.full_major before the loop: WORSE (0.04%);
     mutable module-level state (Account.add_account registry etc.)
     leaks into subsequent iterations non-deterministically. *)
let () =
  AflPersistent.run (fun () ->
      match read_scenario () with
      | None -> ()
      | Some bytes ->
          let codes = decode_bytes bytes in
          Bakeoff_stateful.record_scenario
            ~idx:!iteration_count
            ~codes
            ~decode:Bakeoff_stateful.decode_step ;
          if
            not
              (Bakeoff_stateful.run_scenario Bakeoff_stateful.fixed_specs codes)
          then incr divergences ;
          incr iteration_count)
