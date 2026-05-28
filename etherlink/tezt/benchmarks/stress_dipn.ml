(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Michelson runtime capacity benchmark
   Invocation:   dune exec etherlink/tezt/benchmarks/main.exe -- \
                   --file stress_dipn.ml [opts]
   Subject:      Macro-benchmark for the worst-case Michelson [DIP n]
                 instruction. The contract builds a deep stack and then
                 loops over many [DIP 20 {}] noops, exercising stack
                 manipulation. Tracks per-block Michelson gas via the
                 Tezlink operations RPC and reports median/p90/wall
                 capacity in MGas/s.

                 Runs against a single standalone EVM node in sandbox mode
                 with the Tezos (Michelson) runtime enabled. No L1 node, no
                 rollup node, no protocol activation.
*)

open Etherlink_benchmark_lib
open Benchmark_utils
open Tezt_etherlink

let alias = "stress_DIPN"

(* Spin up a standalone EVM node in regular sandbox mode with the Tezos
   (Michelson) runtime enabled, and return both the node and a Client whose
   default endpoint is the node's [/tezlink] sub-path.

   This used to use [Evm_node.Tezlink_sandbox] mode but that mode forces
   [spawn_rpc], whose fork seems to disrupt kqueue/libev FIFO notifications
   on macOS and stops internal events from streaming live (see
   MICHELSON_BENCHMARK.md). The regular sandbox + [with_runtimes:[Tezos]]
   reaches the same Michelson runtime without needing [spawn_rpc]. *)
let init_michelson_sandbox ~tez_bootstrap_accounts =
  let* sequencer =
    Test_helpers.init_sequencer_sandbox
      ~tez_bootstrap_accounts
      ~with_runtimes:[Tezos]
        (* [stress_DIPN] consumes well above the L1 default; bump the per-tx
           cap so simulation and execution can run it. *)
      ~maximum_gas_per_transaction:1_000_000_000L
        (* Raise the Michelson per-block cap so that a single batch packing
           many full-gas [stress_DIPN] calls survives the OCaml-side
           batch-sum check in tezlink_prevalidation.ml. The default 3M
           (= per-op cap) only fits one full call per block. *)
      ~michelson_hard_gas_limit_per_block:1_000_000_000
      ()
  in
  let* client =
    Client.init ~endpoint:(Tezlink_utils.tezlink_endpoint sequencer) ()
  in
  return (sequencer, client)

let test_capacity () =
  Test.register
    ~__FILE__
    ~title:"Capacity of Michelson runtime (stress_DIPN)"
    ~tags:
      [
        "benchmark";
        "ci_disabled";
        "michelson";
        "tezlink";
        "capacity";
        "stress_dipn";
      ]
    ~uses_node:false
    ~uses:
      [
        Constant.octez_evm_node;
        Constant.octez_client;
        Constant.WASM.evm_kernel;
        Constant.smart_rollup_installer;
      ]
  @@ fun () ->
  (* [Test_helpers.init_sequencer_sandbox] hardcodes
     [time_between_blocks = Nothing], so block production is Manual: the
     driver below drives every block via [Rpc.produce_block]. Auto mode is
     rejected up front rather than silently behaving as Manual. *)
  (match parameters.time_between_blocks with
  | `Manual _ -> ()
  | `Auto _ ->
      Test.fail
        "stress_dipn runs in Manual block-production mode only (use -T \
         manual:T)") ;
  let nb_lanes = Option.value parameters.accounts ~default:5 in
  let signers =
    Account.Bootstrap.keys |> Array.to_list
    |> List.filteri (fun i _ -> i < nb_lanes)
  in

  let* sequencer, client =
    init_michelson_sandbox ~tez_bootstrap_accounts:signers
  in
  let tezlink_endpoint = Tezlink_utils.tezlink_foreign_endpoint sequencer in
  let endpoint = Client.Foreign_endpoint tezlink_endpoint in
  let bootstrap1 = Constant.bootstrap1 in

  (* Make sure at least one block past genesis exists. *)
  let* _ = Rpc.produce_block sequencer in

  Log.report "Originating %s contract" alias ;
  let code = Contracts.Michelson.stress_DIPN () in
  let* contract =
    Tezlink_utils.originate_contract
      ~client
      ~endpoint
      ~src:bootstrap1.alias
      ~alias
      ~code
      ~init:"Unit"
      ()
  in
  Log.info "Originated %s at %s (forcing block to apply)" alias contract ;
  let* res = Rpc.produce_block sequencer in
  (match res with
  | Ok _ -> ()
  | Error _ -> Test.fail "produce_block after origination failed") ;
  let* () = Lwt_unix.sleep 0.5 in

  Log.report "Estimating gas for one call to %s" contract ;
  let* milligas =
    Tezlink_utils.estimate_consumed_milligas
      ~client
      ~endpoint
      ~sequencer
      ~giver:bootstrap1.alias
      ~receiver:contract
      ~drive_block:true
      ()
  in
  let gas = (milligas + 999) / 1000 in
  let gas_limit = gas + 100 in
  Log.info
    "Per-call cost: %d milligas (%d gas); using gas_limit=%d"
    milligas
    gas
    gas_limit ;

  let batch_size = parameters.batch_size in
  let iterations = parameters.iterations in
  Log.report
    "Running %d iterations × batch_size=%d across %d lane(s)"
    iterations
    batch_size
    (List.length signers) ;

  let* baselines =
    Lwt_list.map_s
      (fun (signer : Account.key) ->
        let* c =
          Tezlink_utils.get_counter
            ~tezlink_endpoint
            ~pkh:signer.public_key_hash
            ()
        in
        return (signer, c))
      signers
  in

  let expected =
    List.map
      (fun ((signer : Account.key), baseline) ->
        (signer.public_key_hash, baseline + (iterations * batch_size), baseline))
      baselines
  in
  (* Snapshot a recent block hash to reuse as the operation [branch] across
     all batches. A branch is valid for many blocks; we refresh periodically
     inside the lane loop to be safe under long runs. *)
  let* initial_branch = Tezlink_utils.get_branch client in
  let branch_ref = ref initial_branch in

  let* _result, visited_levels =
    Tezlink_utils.monitor_michelson_gasometer
      ~sequencer
      ~tezlink_endpoint
      ~client
    @@ fun () ->
    let signer_baselines = baselines in
    (* Iterations are stepped: all lanes inject their batch for iteration N
       in parallel, then we drive the block carrying those batches and move
       on to N+1. One block carries batches from every lane. *)
    Lwt_list.iter_s
      (fun iteration ->
        Log.report "Iteration %d (%d lane(s))" iteration (List.length signers) ;
        (* Refresh the branch every 20 iterations. *)
        let* () =
          if iteration > 1 && iteration mod 20 = 0 then (
            let* b = Tezlink_utils.get_branch client in
            branch_ref := b ;
            unit)
          else unit
        in
        let* () =
          Lwt_list.iter_p
            (fun ((signer : Account.key), baseline) ->
              let counter = baseline + ((iteration - 1) * batch_size) + 1 in
              Tezlink_utils.batch_calls
                ~client
                ~tezlink_endpoint
                ~branch:!branch_ref
                ~counter
                ~signer
                ~receiver:contract
                ~gas_limit
                  (* Fee must cover per-gas base fee; sandbox + Tezos runtime
                     uses ~0.01 mutez/gas, so ~10k mutez per ~1M-gas call. *)
                ~fee:15_000
                ~batch_size
                ())
            signer_baselines
        in
        let iteration_expected =
          List.map
            (fun ((signer : Account.key), baseline) ->
              ( signer.public_key_hash,
                baseline + (iteration * batch_size),
                baseline + ((iteration - 1) * batch_size) ))
            signer_baselines
        in
        let* res = Rpc.produce_block sequencer in
        (match res with
        | Ok _ -> ()
        | Error _ -> Test.fail "produce_block failed at iteration %d" iteration) ;
        let* _ =
          Tezlink_utils.confirm_counters
            ~tezlink_endpoint
            ~expected:iteration_expected
            ()
        in
        unit)
      (List.init iterations succ)
  in
  (* Final confirmation that all expected counters were reached. *)
  let* _confirmed, _dropped =
    Tezlink_utils.confirm_counters ~tezlink_endpoint ~expected ()
  in
  if parameters.check_success then
    Tezlink_utils.check_levels_applied ~client ~endpoint visited_levels
  else unit

let register () = test_capacity ()
