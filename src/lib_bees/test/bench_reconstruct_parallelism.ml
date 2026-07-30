(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Lib_bees task worker / DAL cryptobox
    Invocation:   dune exec src/lib_bees/test/bench_reconstruct_parallelism.exe
    Subject:      Micro-benchmark isolating the task-worker domain pool's
                  actual concurrent throughput on the DAL shard-reconstruction
                  workload, independent of DAL node/network/protocol timing
                  (baking, gossip, the amplificator's random start delay).
*)

open Mocked_worker
module Cryptobox = Tezos_crypto_dal.Cryptobox
module Task_worker =
  Tezos_bees.Task_worker.Make
    (Bees_encoding)
    (Stderr_event.Make (Bees_encoding))

(* The real protocol parameters, from [proto_alpha]'s
   [default_cryptobox_parameters]. Using these requires the real trusted setup
   (see [setup] below). *)
let real_parameters =
  Cryptobox.
    {
      page_size = 3967;
      slot_size = 380_832;
      redundancy_factor = 8;
      number_of_shards = 512;
    }

(* [Cryptobox.Internal_for_tests.init_prover_dal] only provides a small fake
   SRS (max size 512 on G1), so these parameters must stay small enough to fit
   it. They still exercise genuine FFT + shard-proof computation, but on a
   working set small enough to sit in cache — which is exactly the artefact
   that could hide a size-dependent bottleneck. Prefer the real parameters
   above; this mode is for a fast smoke test only. *)
let fake_parameters =
  Cryptobox.
    {
      redundancy_factor = 4;
      page_size = 64;
      slot_size = 2048;
      number_of_shards = 16;
    }

let use_fake_srs = Sys.getenv_opt "BENCH_FAKE_SRS" <> None

let parameters = if use_fake_srs then fake_parameters else real_parameters

(* Mirrors [Amplificator.reconstruct] (not exposed in amplificator.mli): the
   actual CPU-bound work dispatched to the domain pool in production. *)
let reconstruct cryptobox precomputation shards =
  match Cryptobox.polynomial_from_shards cryptobox shards with
  | Error _ -> Stdlib.failwith "polynomial_from_shards"
  | Ok polynomial ->
      let shards = Cryptobox.shards_from_polynomial cryptobox polynomial in
      let shard_proofs =
        Cryptobox.prove_shards cryptobox ~precomputation ~polynomial
      in
      (List.of_seq shards, shard_proofs)

let setup () =
  (if use_fake_srs then Cryptobox.Internal_for_tests.init_prover_dal ()
   else
     (* [init_prover_dal] is an Lwt function and we are inside the Eio main
        loop, hence the bridge. [fetch_trusted_setup:false] keeps the benchmark
        from silently downloading hundreds of megabytes: the setup is expected
        to be installed already. *)
     match
       Lwt_eio.run_lwt (fun () ->
           Cryptobox.init_prover_dal
             ~find_srs_files:Tezos_base.Dal_srs.find_trusted_setup_files
             ~fetch_trusted_setup:false
             ())
     with
     | Ok () -> ()
     | Error _ ->
         Stdlib.failwith
           "Cryptobox.init_prover_dal failed: the DAL trusted setup was not \
            found. Install it with scripts/install_dal_trusted_setup.sh, or \
            run with BENCH_FAKE_SRS=1 for a (much less meaningful) small-SRS \
            run.") ;
  match Cryptobox.make parameters with
  | Error (`Fail msg) ->
      Stdlib.failwith (Printf.sprintf "Cryptobox.make: %s" msg)
  | Ok cryptobox -> (
      let slot =
        Bytes.init parameters.slot_size (fun i -> Char.chr (i land 0xff))
      in
      match Cryptobox.polynomial_from_slot cryptobox slot with
      | Error _ -> Stdlib.failwith "polynomial_from_slot"
      | Ok polynomial -> (
          let needed =
            parameters.number_of_shards / parameters.redundancy_factor
          in
          let shards =
            Cryptobox.shards_from_polynomial cryptobox polynomial
            |> Seq.take needed |> List.of_seq
          in
          match Cryptobox.precompute_shards_proofs cryptobox with
          | Error _ -> Stdlib.failwith "precompute_shards_proofs"
          | Ok precomputation -> (cryptobox, precomputation, shards)))

(* A single task repeats [reconstruct] [work_multiplier] times, to inflate
   per-task duration into the ~seconds range (the fake SRS caps how large
   [parameters] can be, so this is how we approximate the real ~13s/task seen
   in the E2E test without needing the real, much larger SRS). This matters:
   with tasks lasting only tens of ms, fixed per-dispatch/queue overhead can
   dominate and swamp any real concurrency signal. *)
let reconstruct_n_times ~work_multiplier cryptobox precomputation shards =
  for _ = 1 to work_multiplier do
    let (_ : Cryptobox.shard list * Cryptobox.shard_proof array) =
      reconstruct cryptobox precomputation shards
    in
    ()
  done

(* Per-phase timing of one reconstruction. Attributing time to the three
   phases separately is what tells apart a phase that scales across domains
   from one that does not: run alone, each phase takes some baseline time; run
   alongside [d-1] siblings, a phase that parallelises keeps that time, whereas
   a fully serialised one takes [d] times longer. *)
type phases = {
  from_shards : float;
  to_shards : float;
  prove : float;
  materialise : float;
}

(* The evaluation order here matches [reconstruct] exactly, so that the timing
   does not perturb what it measures.

   Note that [shards_from_polynomial] is eager despite returning a [Seq]: its
   loop computes the FFT codeword and all [number_of_shards] share arrays
   before returning (see cryptobox.ml). The subsequent [List.of_seq] therefore
   costs nothing, and the interesting boundary is the one right after
   [shards_from_polynomial] — without it, that phase's cost is silently
   attributed to [prove_shards]. *)
let reconstruct_timed cryptobox precomputation shards =
  let t0 = Unix.gettimeofday () in
  match Cryptobox.polynomial_from_shards cryptobox shards with
  | Error _ -> Stdlib.failwith "polynomial_from_shards"
  | Ok polynomial ->
      let t1 = Unix.gettimeofday () in
      let shards_seq = Cryptobox.shards_from_polynomial cryptobox polynomial in
      let t2 = Unix.gettimeofday () in
      let (_ : Cryptobox.shard_proof array) =
        Cryptobox.prove_shards cryptobox ~precomputation ~polynomial
      in
      let t3 = Unix.gettimeofday () in
      let (_ : Cryptobox.shard list) = List.of_seq shards_seq in
      let t4 = Unix.gettimeofday () in
      {
        from_shards = t1 -. t0;
        to_shards = t2 -. t1;
        prove = t3 -. t2;
        materialise = t4 -. t3;
      }

let bench_phases ~n_tasks ~domains cryptobox precomputation shards =
  let run n =
    let inputs = List.init n (fun _ -> List.to_seq shards) in
    Task_worker.Internal_test.launch_tasks_and_wait_domains
      "reconstruct_phases"
      (reconstruct_timed cryptobox precomputation)
      inputs
      domains
    |> List.filter_map Result.to_option
  in
  (* Pinning a new domain count tears down and rebuilds the pool; without this
     throwaway run its cost would land inside the measured phases. *)
  let (_ : phases list) = run 1 in
  run n_tasks

let mean f l =
  match l with
  | [] -> 0.
  | _ ->
      List.fold_left (fun acc x -> acc +. f x) 0. l
      /. float_of_int (List.length l)

(* Runs [n_tasks] reconstructions concurrently on a pool pinned to [domains]
   domains, with no artificial delay between them (unlike the amplificator's
   random start delay), and returns the total wall-clock time. *)
let bench ~n_tasks ~work_multiplier ~domains cryptobox precomputation shards =
  let inputs = List.init n_tasks (fun _ -> List.to_seq shards) in
  let start = Unix.gettimeofday () in
  let results =
    Task_worker.Internal_test.launch_tasks_and_wait_domains
      "reconstruct_bench"
      (reconstruct_n_times ~work_multiplier cryptobox precomputation)
      inputs
      domains
  in
  let elapsed = Unix.gettimeofday () -. start in
  List.iter
    (function Ok () -> () | Error _ -> Stdlib.failwith "reconstruct failed")
    results ;
  elapsed

(* Measures the same total amount of work without the pool at all: [n_tasks]
   reconstructions run back to back on the main domain. This is the honest
   denominator for a speedup, because it contains no dispatch, no queueing and
   no domain bookkeeping — so it cannot flatter the pool. *)
let bench_sequential ~n_tasks ~work_multiplier cryptobox precomputation shards =
  let start = Unix.gettimeofday () in
  for _ = 1 to n_tasks do
    reconstruct_n_times
      ~work_multiplier
      cryptobox
      precomputation
      (List.to_seq shards)
  done ;
  Unix.gettimeofday () -. start

(* Same workload on raw [Domain.spawn], with no Eio and no task worker in the
   picture. This is the control experiment: if this scales but the pool does
   not, the serialisation lives in lib_bees/Eio; if neither scales, it lives in
   the cryptobox/OCaml layer itself. *)
let bench_raw_domains ~n_tasks ~work_multiplier cryptobox precomputation shards
    =
  let start = Unix.gettimeofday () in
  let spawned =
    List.init (n_tasks - 1) (fun _ ->
        Domain.spawn (fun () ->
            reconstruct_n_times
              ~work_multiplier
              cryptobox
              precomputation
              (List.to_seq shards)))
  in
  (* Do one share on the current domain too, so [n_tasks] run at once. *)
  reconstruct_n_times
    ~work_multiplier
    cryptobox
    precomputation
    (List.to_seq shards) ;
  List.iter Domain.join spawned ;
  Unix.gettimeofday () -. start

(* Environment overrides, so that the shape of the experiment can be changed
   without recompiling: BENCH_TASKS, BENCH_WORK, BENCH_DOMAINS (comma-separated). *)
let env_int name default =
  match Sys.getenv_opt name with
  | None -> default
  | Some s -> (
      match int_of_string_opt (String.trim s) with
      | Some v when v > 0 -> v
      | _ -> Stdlib.failwith (Printf.sprintf "%s: expected a positive int" name)
      )

let env_domains default =
  match Sys.getenv_opt "BENCH_DOMAINS" with
  | None -> default
  | Some s -> (
      String.split_on_char ',' s
      |> List.filter_map (fun part ->
             match int_of_string_opt (String.trim part) with
             | Some v when v > 0 -> Some v
             | Some _ | None -> None)
      |> function
      | [] -> Stdlib.failwith "BENCH_DOMAINS: expected e.g. 1,2,4"
      | l -> l)

let () =
  with_hive_eio @@ fun _ ->
  let n_tasks = env_int "BENCH_TASKS" 5 in
  (* 1 by default: with the real parameters a single reconstruction already
     takes seconds, so there is no need to inflate the duration by repetition —
     and repetition would keep the working set in cache, which is precisely
     what we do not want to measure. *)
  let work_multiplier = env_int "BENCH_WORK" 1 in
  let domain_counts = env_domains [1; 2; 4; 5] in
  (* Exercises the production path: [set_desired_domains] must be called before
     any task is submitted, and [launch_task] then honours it without any
     [Internal_test] pinning. *)
  (match Sys.getenv_opt "BENCH_SET_DOMAINS" with
  | None -> ()
  | Some s -> (
      match int_of_string_opt (String.trim s) with
      | Some n when n > 0 -> Task_worker.set_desired_domains n
      | _ -> Stdlib.failwith "BENCH_SET_DOMAINS: expected a positive int")) ;
  let cryptobox, precomputation, shards = setup () in

  Printf.printf
    "tasks=%d  work_multiplier=%d  pool default domains=%d  \
     recommended_domain_count=%d\n"
    n_tasks
    work_multiplier
    (Task_worker.number_of_domains ())
    (Domain.recommended_domain_count ()) ;
  Printf.printf
    "SRS=%s  slot_size=%d number_of_shards=%d redundancy_factor=%d\n"
    (if use_fake_srs then "FAKE (small, cache-resident — smoke test only)"
     else "real")
    parameters.slot_size
    parameters.number_of_shards
    parameters.redundancy_factor ;
  (* Echoed so that an OCAMLRUNPARAM override can be seen to have taken effect
     rather than assumed: a silently rejected setting would void the
     experiment it is meant to support. *)
  let gc = Gc.get () in
  Printf.printf
    "minor_heap_size=%d words (%.1f MiB)  space_overhead=%d\n"
    gc.Gc.minor_heap_size
    (float_of_int gc.Gc.minor_heap_size *. 8. /. 1048576.)
    gc.Gc.space_overhead ;
  (* The crypto path allocates large bigarrays. Any block bigger than
     [custom_minor_max_size] bypasses the minor heap and is allocated straight
     into the *shared* major heap, where its GC pressure is governed by
     [custom_major_ratio] — not by [space_overhead] nor by [minor_heap_size].
     These are therefore the knobs that matter here. *)
  Printf.printf
    "custom_major_ratio=%d  custom_minor_ratio=%d  custom_minor_max_size=%d \
     bytes\n\
     %!"
    gc.Gc.custom_major_ratio
    gc.Gc.custom_minor_ratio
    gc.Gc.custom_minor_max_size ;

  (* Warm up once, off the clock: the first reconstruction pays for lazy SRS
     setup and code paths not yet resident. *)
  reconstruct_n_times
    ~work_multiplier:1
    cryptobox
    precomputation
    (List.to_seq shards) ;

  (* Allocation profile of a single reconstruction. Relevant because words
     allocated straight into the *shared* (major) heap are the ones whose
     allocation needs cross-domain synchronisation, unlike domain-local minor
     allocation; a high major/promoted figure per task is what would make four
     concurrent reconstructions contend. *)
  let () =
    let before = Gc.quick_stat () in
    reconstruct_n_times
      ~work_multiplier:1
      cryptobox
      precomputation
      (List.to_seq shards) ;
    let after = Gc.quick_stat () in
    let mib words = words *. 8. /. 1048576. in
    let minor = after.Gc.minor_words -. before.Gc.minor_words in
    let promoted = after.Gc.promoted_words -. before.Gc.promoted_words in
    let major = after.Gc.major_words -. before.Gc.major_words in
    Printf.printf
      "\n\
       allocation for ONE reconstruction\n\
      \  minor      : %12.0f words (%7.2f MiB)\n\
      \  promoted   : %12.0f words (%7.2f MiB)\n\
      \  major      : %12.0f words (%7.2f MiB)   <- shared heap\n\
      \  minor GCs  : %12d\n\
      \  major GCs  : %12d\n\
       %!"
      minor
      (mib minor)
      promoted
      (mib promoted)
      major
      (mib major)
      (after.Gc.minor_collections - before.Gc.minor_collections)
      (after.Gc.major_collections - before.Gc.major_collections)
  in

  (* Each repetition measures its own sequential baseline and then every domain
     count, so that a speedup is always a ratio of two timings taken close
     together. This pairing is what makes the numbers usable: on a machine whose
     background load drifts, the absolute wall times wander by ±25% between
     repetitions while the within-repetition ratios stay stable. Reporting the
     median over repetitions then removes the remaining outliers. *)
  let repeats = env_int "BENCH_REPEAT" 1 in
  let median l =
    match List.sort compare l with
    | [] -> 0.
    | sorted ->
        let n = List.length sorted in
        List.nth sorted (n / 2)
  in
  let samples = List.map (fun d -> (d, ref [])) domain_counts in
  let seq_samples = ref [] and raw_samples = ref [] in

  for r = 1 to repeats do
    let sequential =
      bench_sequential ~n_tasks ~work_multiplier cryptobox precomputation shards
    in
    seq_samples := sequential :: !seq_samples ;
    let raw =
      bench_raw_domains
        ~n_tasks
        ~work_multiplier
        cryptobox
        precomputation
        shards
    in
    raw_samples := (sequential /. raw) :: !raw_samples ;
    List.iter
      (fun (domains, acc) ->
        (* Switching [domains] tears down and recreates the whole worker pool
           (see [Task_worker.Internal_test]'s domain-pinning logic), which is
           itself costly. Warm up the pool for this domain count with a
           throwaway run before the timed one, so that one-time recreation cost
           doesn't swamp the signal we actually care about. *)
        let (_ : float) =
          bench
            ~n_tasks:1
            ~work_multiplier:1
            ~domains
            cryptobox
            precomputation
            shards
        in
        let elapsed =
          bench
            ~n_tasks
            ~work_multiplier
            ~domains
            cryptobox
            precomputation
            shards
        in
        acc := (sequential /. elapsed) :: !acc)
      samples ;
    if repeats > 1 then Printf.printf "  repetition %d/%d done\n%!" r repeats
  done ;

  Printf.printf
    "\n\
     sequential (no pool)  : %7.3fs median of %d  (%.3fs per task)\n\
     raw Domain.spawn      : %6.2fx median speedup  (control: no Eio, no task \
     worker)\n\n"
    (median !seq_samples)
    repeats
    (median !seq_samples /. float_of_int n_tasks)
    (median !raw_samples) ;

  Printf.printf "domains   speedup(median)   min    max    ideal   efficiency\n" ;
  Printf.printf
    "------------------------------------------------------------------\n%!" ;
  List.iter
    (fun (domains, acc) ->
      let l = !acc in
      let med = median l in
      (* More domains than tasks cannot help: at most [n_tasks] run at once. *)
      let ideal = float_of_int (min domains n_tasks) in
      Printf.printf
        "%7d          %6.2fx   %5.2f  %5.2f   %4.1fx   %5.0f%%\n%!"
        domains
        med
        (List.fold_left min infinity l)
        (List.fold_left max 0. l)
        ideal
        (100. *. med /. ideal))
    samples ;

  Printf.printf
    "\n\
     speedup = sequential / wall, paired within each repetition.\n\
     Efficiency near 100%% means the pool scales; near %d%% means the work is \
     serialised despite the extra domains.\n\
     %!"
    (100 / max 1 (min (List.fold_left max 1 domain_counts) n_tasks)) ;

  (* Which of the three phases is responsible for the ceiling: compare each
     phase's mean per-task duration alone (1 domain, so tasks run one after the
     other at full speed) against its duration under contention. A ratio near 1
     means the phase parallelises; a ratio near [max_domains] means it does
     not. *)
  let max_domains = List.fold_left max 1 domain_counts in
  if max_domains > 1 then (
    let alone =
      bench_phases ~n_tasks ~domains:1 cryptobox precomputation shards
    in
    let together =
      bench_phases ~n_tasks ~domains:max_domains cryptobox precomputation shards
    in
    Printf.printf
      "\n\
       per-phase mean duration per task (seconds)\n\
       phase                     1 domain   %d domains   slowdown\n\
       ------------------------------------------------------------\n\
       %!"
      max_domains ;
    let row name f =
      let a = mean f alone and t = mean f together in
      Printf.printf
        "%-24s  %8.3f   %9.3f   %6.2fx\n%!"
        name
        a
        t
        (if a > 0. then t /. a else 0.)
    in
    row "polynomial_from_shards" (fun p -> p.from_shards) ;
    row "shards_from_polynomial" (fun p -> p.to_shards) ;
    row "prove_shards" (fun p -> p.prove) ;
    row "List.of_seq (free)" (fun p -> p.materialise) ;
    (* Self-check of the invariant documented on [set_desired_domains]: now that
       the pool has run, resizing it must be refused rather than silently
       ignored. *)
    (match Task_worker.set_desired_domains 1 with
    | () ->
        Printf.printf
          "\n\
           WARNING: set_desired_domains was accepted after the pool started; \
           its guard is not working\n\
           %!"
    | exception Invalid_argument _ ->
        Printf.printf
          "\nset_desired_domains correctly refused after pool start\n%!") ;
    Printf.printf
      "\n\
       slowdown ~1x  : phase scales across domains\n\
       slowdown ~%dx  : phase is serialised (it is the ceiling)\n\
       %!"
      max_domains)
