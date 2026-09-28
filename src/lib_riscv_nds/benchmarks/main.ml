(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(* SPDX-FileCopyrightText: 2026 Trilitech <contact@trili.tech>               *)
(*                                                                           *)
(*****************************************************************************)

(** Entry point for the NDS-vs-Irmin storage benchmarks.

    Two scenarios are available via [--scenario]:

    - [mix] (default): a single run — populate, commit, checkout, then a
      50/50 read/write mix with a root hash every [--hash-every] ops.

    - [erc20]: models an Etherlink-style EVM chain doing ERC-20 transfers.
      Assuming ~[--ops-per-tx] storage operations per transfer and a block
      cut every 0.5s (one root hash per block), it sweeps a range of context
      sizes and reports the *effective* throughput — ops/s and tx/s — once
      the per-block root-hash cost is folded in. This shows how far each
      backend can go towards the 10k tx/s target as the context grows.

    Usage:
    {v
      dune exec src/lib_riscv_nds/benchmarks/main.exe -- [OPTIONS]

      --scenario mix|erc20|erc20-trace
                         which scenario to run (default mix)

      common:
      --key-size N       key size in bytes (default 32)
      --value-size N     value size in bytes (default 32)
      --seed N           PRNG seed (default 0)
      --commit           finalize with a full commit (persist to disk)
                         instead of an in-memory root hash
      --commit-every-block N
                         when --commit is set, commit every N blocks
                         (default: 1)
      --checkout         check out the committed context before each block
                         (implies --commit)
      --base-dir DIR     where to put the on-disk data
                         (default: a fresh directory under $TMPDIR)
      --keep             do not delete the on-disk data at the end
      --prepare-only     populate, commit, save metadata, then stop
                         (implies --keep)
      --reuse-prepared   reuse metadata from a previous --prepare-only run
                         (implies --keep)

      mix scenario:
      --populate N       key/value pairs to insert before commit (default 100000)
      --ops N            operations in the timed phase (default 1000000)
      --hash-every N     compute a root hash every N operations (default 200000)

      erc20 scenario:
      --context-sizes L  comma-separated context sizes to sweep
                         (default 100000,500000,1000000)
      --blocks N         number of blocks to run per context size (default 5)
      --block-ops N      storage ops per block (default 100000, i.e. 5000
                         ERC-20 tx at --ops-per-tx 20)
      --ops-per-tx N     storage ops per ERC-20 transfer (default 20)
      --tx-per-block N   (`erc20-trace`) transaction trace repetitions per block
                         (default 5000)
      --accounts N       (`erc20-trace`) number of accounts to cycle through
                         as senders/receivers (default 100000)
      --contracts N      (`erc20-trace`) number of contracts to cycle through
                         (default 1)
    v} *)

open Bench

(* The chain-level target: 10k ERC-20 transfers per second. *)
let target_tx_per_s = 10_000.

let default_params =
  {
    n_populate = 100_000;
    n_ops = 1_000_000;
    hash_every = 200_000;
    commit_per_block = false;
    commit_every_block = 1;
    checkout_per_block = false;
    read_ratio = 0.5;
    insert_ratio = 0.5;
    key_size = 32;
    value_size = 32;
    seed = 0;
    base_dir = "";
    keep = false;
    prepare_only = false;
    reuse_prepared = false;
  }

type scenario = Mix | Erc20 | Erc20_trace

type cli = {
  scenario : scenario;
  params : params;
  context_sizes : int list;
  blocks : int;
  block_ops : int;
  ops_per_tx : int;
  tx_per_block : int;
  n_accounts : int;
  n_contracts : int;
}

let default_cli =
  {
    scenario = Mix;
    params = default_params;
    context_sizes = [100_000; 500_000; 1_000_000];
    blocks = 5;
    block_ops = 100_000;
    ops_per_tx = 20;
    tx_per_block = 5_000;
    n_accounts = 100_000;
    n_contracts = 1;
  }

let usage () =
  prerr_endline
    "usage: main.exe [--scenario mix|erc20|erc20-trace] [--key-size N] \
     [--value-size N] [--seed N] [--commit] [--commit-every-block N] \
     [--checkout] [--base-dir DIR] [--keep] [--prepare-only] \
     [--reuse-prepared] [--populate N] [--ops N] [--hash-every N] \
     [--context-sizes N,N,...] [--blocks N] [--block-ops N] [--ops-per-tx N] \
     [--tx-per-block N] [--accounts N] [--contracts N]" ;
  exit 1

let parse_sizes s =
  String.split_on_char ',' s
  |> List.filter (fun x -> x <> "")
  |> List.map int_of_string

let parse_args () =
  let set_params c f = {c with params = f c.params} in
  let rec loop (c : cli) = function
    | [] -> c
    | "--scenario" :: "mix" :: rest -> loop {c with scenario = Mix} rest
    | "--scenario" :: "erc20" :: rest -> loop {c with scenario = Erc20} rest
    | "--scenario" :: "erc20-trace" :: rest ->
        loop {c with scenario = Erc20_trace} rest
    | "--populate" :: n :: rest ->
        loop
          (set_params c (fun p -> {p with n_populate = int_of_string n}))
          rest
    | "--ops" :: n :: rest ->
        loop (set_params c (fun p -> {p with n_ops = int_of_string n})) rest
    | "--hash-every" :: n :: rest ->
        loop
          (set_params c (fun p -> {p with hash_every = int_of_string n}))
          rest
    | "--key-size" :: n :: rest ->
        loop (set_params c (fun p -> {p with key_size = int_of_string n})) rest
    | "--value-size" :: n :: rest ->
        loop
          (set_params c (fun p -> {p with value_size = int_of_string n}))
          rest
    | "--seed" :: n :: rest ->
        loop (set_params c (fun p -> {p with seed = int_of_string n})) rest
    | "--base-dir" :: d :: rest ->
        loop (set_params c (fun p -> {p with base_dir = d})) rest
    | "--keep" :: rest ->
        loop (set_params c (fun p -> {p with keep = true})) rest
    | "--prepare-only" :: rest ->
        loop
          (set_params c (fun p -> {p with prepare_only = true; keep = true}))
          rest
    | "--reuse-prepared" :: rest ->
        loop
          (set_params c (fun p -> {p with reuse_prepared = true; keep = true}))
          rest
    | "--commit" :: rest ->
        loop (set_params c (fun p -> {p with commit_per_block = true})) rest
    | "--commit-every-block" :: n :: rest ->
        loop
          (set_params c (fun p ->
               {
                 p with
                 commit_per_block = true;
                 commit_every_block = int_of_string n;
               }))
          rest
    | "--checkout" :: rest ->
        (* Checking out a block requires a commit to target. *)
        loop
          (set_params c (fun p ->
               {p with checkout_per_block = true; commit_per_block = true}))
          rest
    | "--context-sizes" :: l :: rest ->
        loop {c with context_sizes = parse_sizes l} rest
    | "--blocks" :: n :: rest -> loop {c with blocks = int_of_string n} rest
    | "--block-ops" :: n :: rest ->
        loop {c with block_ops = int_of_string n} rest
    | "--ops-per-tx" :: n :: rest ->
        loop {c with ops_per_tx = int_of_string n} rest
    | "--tx-per-block" :: n :: rest ->
        loop {c with tx_per_block = int_of_string n} rest
    | "--accounts" :: n :: rest ->
        loop {c with n_accounts = int_of_string n} rest
    | "--contracts" :: n :: rest ->
        loop {c with n_contracts = int_of_string n} rest
    | _ -> usage ()
  in
  let args = match Array.to_list Sys.argv with _ :: rest -> rest | [] -> [] in
  loop default_cli args

let backends : (module BACKEND) list =
  [(module Nds_backend); (module Irmin_backend)]

let resolve_base_dir params =
  if params.base_dir <> "" then params.base_dir
  else
    Filename.concat
      (Filename.get_temp_dir_name ())
      (Printf.sprintf "octez_nds_bench_%d" (Unix.getpid ()))

(* Render an ops/second figure compactly. *)
let human r =
  if r >= 1_000_000. then Printf.sprintf "%.2fM" (r /. 1_000_000.)
  else if r >= 1_000. then Printf.sprintf "%.1fk" (r /. 1_000.)
  else Printf.sprintf "%.0f" r

(* ---------------------------------------------------------------------- *)
(* mix scenario                                                           *)
(* ---------------------------------------------------------------------- *)

let run_mix cli =
  let base_dir = resolve_base_dir cli.params in
  let params = {cli.params with base_dir} in
  Utils.mkdir_p base_dir ;
  let finalize_label =
    if params.commit_per_block then "commit every" else "hash every"
  in
  Format.printf
    "@[<v>NDS vs Irmin storage benchmark (scenario: mix)@,\
    \  key size   : %d bytes@,\
    \  value size : %d bytes@,\
    \  %s : %d ops@,\
    \  seed       : %d@,\
    \  data dir   : %s@]@.@."
    params.key_size
    params.value_size
    finalize_label
    (commit_interval_ops params)
    params.seed
    base_dir ;
  let workload = make_workload params in
  print_workload workload ;
  Format.printf "@." ;
  Lwt_main.run
  @@ Lwt_list.iter_s
       (fun (module B : BACKEND) ->
         let open Lwt_syntax in
         Format.printf "Running %s ...@." B.name ;
         let* result = B.run params workload in
         print_result workload result ;
         Format.printf "@." ;
         Lwt.return_unit)
       backends ;
  if params.prepare_only then
    Format.printf "Prepared data kept in %s@." base_dir
  else if not params.keep then Utils.rm_rf base_dir
  else Format.printf "Data kept in %s@." base_dir

(* ---------------------------------------------------------------------- *)
(* erc20 scenario                                                         *)
(* ---------------------------------------------------------------------- *)

(* Run every backend once against a context of [size] keys, returning
   [(size, [(backend_result)...])]. Each backend gets its own fresh
   subdirectory, removed afterwards unless [--keep]. *)
let run_erc20_size cli ~size =
  let open Lwt_syntax in
  let base = resolve_base_dir cli.params in
  let dir = Filename.concat base (Printf.sprintf "ctx_%d" size) in
  let params =
    {
      cli.params with
      base_dir = dir;
      n_populate = size;
      n_ops = cli.blocks * cli.block_ops;
      hash_every =
        (match cli.scenario with
        | Erc20_trace -> trace_ops_per_block ~tx_per_block:cli.tx_per_block
        | Mix | Erc20 -> cli.block_ops);
      (* ERC-20 transfers touch existing accounts: reads and updates on a
         fixed-size context, so hashing cost maps cleanly to [size]. *)
      read_ratio = 0.5;
      insert_ratio = 0.0;
    }
  in
  let workload =
    match cli.scenario with
    | Erc20_trace ->
        make_trace_workload
          params
          ~blocks:cli.blocks
          ~tx_per_block:cli.tx_per_block
          ~n_accounts:cli.n_accounts
          ~n_contracts:cli.n_contracts
    | Mix | Erc20 -> make_workload params
  in
  let* results =
    Lwt_list.map_s
      (fun (module B : BACKEND) ->
        Format.printf "  context %-9d %s ...@." size B.name ;
        B.run params workload)
      backends
  in
  if cli.params.prepare_only then
    List.iter (fun result -> print_result workload result) results ;
  if (not cli.params.keep) && not cli.params.reuse_prepared then Utils.rm_rf dir ;
  Lwt.return (workload, results)

let erc20_block_ops cli =
  match cli.scenario with
  | Erc20_trace -> trace_ops_per_block ~tx_per_block:cli.tx_per_block
  | Mix | Erc20 -> cli.block_ops

let erc20_commit_interval_ops cli =
  let block_ops = erc20_block_ops cli in
  if cli.params.commit_per_block then
    block_ops * max 1 cli.params.commit_every_block
  else block_ops

let print_erc20_table cli rows =
  let finalize =
    if cli.params.commit_per_block then "commit" else "root hash"
  in
  let block_desc =
    if cli.params.checkout_per_block then
      Printf.sprintf "1 checkout + ops + 1 %s" finalize
    else Printf.sprintf "ops + 1 %s" finalize
  in
  Format.printf
    "@[<v>Effective throughput including per-block overhead@,\
     (target: %.0f tx/s = %.0f ops/s; finalization interval = %d ops, %s)@]@.@."
    target_tx_per_s
    (target_tx_per_s *. float_of_int cli.ops_per_tx)
    (erc20_commit_interval_ops cli)
    block_desc ;
  Printf.printf
    "%-10s  %-26s  %10s  %12s  %12s  %12s  %10s  %-8s\n"
    "context"
    "backend"
    "raw ops/s"
    "checkout avg"
    (finalize ^ " avg")
    "eff ops/s"
    "eff tx/s"
    ">=target" ;
  Printf.printf "%s\n" (String.make 112 '-') ;
  List.iter
    (fun (size, (w, results)) ->
      List.iter
        (fun (r : result) ->
          let eff = effective_ops_per_s w r in
          let eff_tx = eff /. float_of_int cli.ops_per_tx in
          Printf.printf
            "%-10d  %-26s  %10s  %10.1fms  %10.1fms  %12s  %10s  %-8s\n"
            size
            r.backend
            (human (raw_ops_per_s w r))
            (1000. *. avg_checkout_time r)
            (1000. *. avg_finalize_time r)
            (human eff)
            (human eff_tx)
            (if eff_tx >= target_tx_per_s then "yes" else "NO"))
        results)
    rows ;
  Printf.printf "%!"

let run_erc20 cli =
  let base_dir = resolve_base_dir cli.params in
  let params = {cli.params with base_dir} in
  let cli = {cli with params} in
  Utils.mkdir_p base_dir ;
  Format.printf
    "@[<v>NDS vs Irmin storage benchmark (scenario: %s)@,\
    \  model      : %.0f tx/s target, ~%d storage ops/tx@,\
    \  block      : %d ops@,\
    \  finalize   : %s every %d ops@,\
    \  blocks/run : %d@,\
    \  key/value  : %d / %d bytes@,\
    \  seed       : %d@,\
    \  data dir   : %s@]@.@."
    (match cli.scenario with
    | Erc20_trace -> "erc20-trace"
    | Mix | Erc20 -> "erc20")
    target_tx_per_s
    cli.ops_per_tx
    (erc20_block_ops cli)
    (let finalize =
       if cli.params.commit_per_block then "commit" else "root hash"
     in
     if cli.params.checkout_per_block then "checkout + ops + " ^ finalize
     else "ops + " ^ finalize)
    (erc20_commit_interval_ops cli)
    cli.blocks
    cli.params.key_size
    cli.params.value_size
    cli.params.seed
    base_dir ;
  let rows =
    Lwt_main.run
    @@ Lwt_list.map_s
         (fun size ->
           let open Lwt_syntax in
           let* r = run_erc20_size cli ~size in
           Lwt.return (size, r))
         cli.context_sizes
  in
  Format.printf "@." ;
  if not cli.params.prepare_only then print_erc20_table cli rows ;
  if cli.params.prepare_only then
    Format.printf "\nPrepared data kept in %s@." base_dir
  else if not cli.params.keep then Utils.rm_rf base_dir
  else Format.printf "\nData kept in %s@." base_dir

let () =
  let cli = parse_args () in
  if cli.params.prepare_only && cli.params.reuse_prepared then usage () ;
  match cli.scenario with
  | Mix -> run_mix cli
  | Erc20 | Erc20_trace -> run_erc20 cli
