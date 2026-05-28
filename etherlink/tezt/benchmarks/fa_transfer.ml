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
                   --file fa_transfer.ml [opts]
   Subject:      Macro-benchmark for the FA-token [transfer] entrypoint.
                 Tokens are minted to every lane signer in a single
                 setup block (admin = bootstrap1), so the measured loop
                 only exercises the [transfer] entrypoint — no
                 deposit/mint on the hot path (cf. the deposit phase in
                 [evm_node_capacity.ml]). Each lane transfers from its
                 own signer to a fixed peer in the ring; tracks
                 per-block Michelson gas via the Tezlink operations RPC
                 and reports median/p90/wall capacity in MGas/s.

                 Runs against a single standalone EVM node in sandbox mode
                 with the Tezos (Michelson) runtime enabled. No L1 node, no
                 rollup node, no protocol activation.
*)

open Etherlink_benchmark_lib
open Benchmark_utils
open Tezt_etherlink

let alias = "fa_transfer"

(* Per-lane balance minted into the FA contract's [ledger] before the
   measured loop. Picked large enough that even a long run (iterations ×
   batch_size × value) never approaches the per-lane balance. *)
let initial_balance = 1_000_000_000_000

(* Amount transferred per call. Kept tiny — the capacity metric measures
   gas, not token movement. *)
let transfer_value = 1

let init_michelson_sandbox ~tez_bootstrap_accounts =
  let* sequencer =
    Test_helpers.init_sequencer_sandbox
      ~tez_bootstrap_accounts
      ~with_runtimes:[Tezos]
      ~maximum_gas_per_transaction:1_000_000_000L
      ~michelson_hard_gas_limit_per_block:1_000_000_000
        (* The setup phase injects one [mint] manager op per lane from
           [bootstrap1], all sharing the same source. The default
           per-source tx-pool cap (1) rejects everything after the first
           one. Match what [bin_benchmark_producer] does (100k) so the
           benchmark scales to arbitrary [nb_lanes]. *)
      ~tx_queue_tx_per_addr_limit:100_000
      ()
  in
  let* client =
    Client.init ~endpoint:(Tezlink_utils.tezlink_endpoint sequencer) ()
  in
  return (sequencer, client)

(* Empty-ledger origination storage. We avoid pre-populating the big_map
   at origination time because Michelson requires [Elt] entries to be in
   strictly ascending key order (by binary address), which the
   base58-encoded bootstrap pkhs are not. Tokens are minted in a
   separate setup phase (one block, off the measured loop). *)
let build_initial_storage ~admin = sf "Pair {} (Pair %S (Pair False 0))" admin

let transfer_arg_str ~from_ ~to_ ~value =
  sf "Pair %S (Pair %S %d)" from_ to_ value

let mint_arg_str ~to_ ~value = sf "Pair %S %d" to_ value

let test_capacity () =
  Test.register
    ~__FILE__
    ~title:"Capacity of Michelson runtime (FA transfer)"
    ~tags:
      [
        "benchmark";
        "ci_disabled";
        "michelson";
        "tezlink";
        "capacity";
        "fa";
        "fa_transfer";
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
  (match parameters.time_between_blocks with
  | `Manual _ -> ()
  | `Auto _ ->
      Test.fail
        "fa_transfer runs in Manual block-production mode only (use -T \
         manual:T)") ;
  let nb_lanes = Option.value parameters.accounts ~default:5 in
  (* Generate one fresh signer per lane. They will be passed alongside
     [bootstrap1] to [init_sequencer_sandbox] via [~tez_bootstrap_accounts]
     and therefore arrive in the kernel's genesis bootstrap-accounts list
     (cf. evm_node.ml ~1935), i.e. pre-funded and pre-revealed at level
     0. This sidesteps the 5-account cap of [Account.Bootstrap.keys]. *)
  let signers =
    List.init nb_lanes (fun i ->
        Account.generate_new_key
          ~algo:Tezos_crypto.Signature.Ed25519
          ~alias:(sf "fa_lane_%d" i))
  in
  let bootstrap1 = Constant.bootstrap1 in

  let* sequencer, client =
    init_michelson_sandbox ~tez_bootstrap_accounts:(bootstrap1 :: signers)
  in

  (* Register every lane signer's secret key with the [Client], so that
     [Client.transfer ~giver:lane.alias] (used in the one-shot gas
     estimation path) can find it. The hot path doesn't need this — it
     signs in-process via [Account.sign_bytes]. *)
  let* () =
    Lwt_list.iter_s
      (fun (s : Account.key) ->
        Client.import_secret_key client s.secret_key ~alias:s.alias)
      signers
  in
  let tezlink_endpoint = Tezlink_utils.tezlink_foreign_endpoint sequencer in
  let endpoint = Client.Foreign_endpoint tezlink_endpoint in

  (* Make sure at least one block past genesis exists. *)
  let* _ = Rpc.produce_block sequencer in

  (* Lane → its [to] address, picked as the next signer in the ring.
     Same destination across iterations; the capacity metric does not
     depend on rotating destinations and a fixed receiver makes the
     gas profile most stable. *)
  let signers_arr = Array.of_list signers in
  let lanes =
    List.mapi
      (fun i (s : Account.key) ->
        let to_ = signers_arr.((i + 1) mod nb_lanes) in
        (s, to_.public_key_hash))
      signers
  in

  Log.report "Originating %s contract" alias ;
  let init = build_initial_storage ~admin:bootstrap1.public_key_hash in
  let code = Contracts.Michelson.fa () in
  let* contract =
    Tezlink_utils.originate_contract
      ~client
      ~endpoint
      ~src:bootstrap1.alias
      ~alias
      ~code
      ~init
      ()
  in
  Log.info "Originated %s at %s (forcing block to apply)" alias contract ;
  let* res = Rpc.produce_block sequencer in
  (match res with
  | Ok _ -> ()
  | Error _ -> Test.fail "produce_block after origination failed") ;
  let* () = Lwt_unix.sleep 0.5 in

  (* Setup phase: admin (bootstrap1) mints [initial_balance] tokens to
     every lane signer. Not on the measured loop — exactly mirrors the
     deposit phase in evm_node_capacity.ml. Each mint is a separate
     [Client.transfer] call; we drive one block at the end to apply
     them all. *)
  Log.report "Minting initial balances to %d lane(s)" (List.length signers) ;
  let* () =
    Lwt_list.iter_s
      (fun (signer : Account.key) ->
        let arg =
          mint_arg_str ~to_:signer.public_key_hash ~value:initial_balance
        in
        Client.transfer
          ~endpoint
          ~burn_cap:Tez.one
          ~fee_cap:(Tez.of_int 10)
          ~gas_limit:1_000_000
          ~amount:Tez.zero
          ~giver:bootstrap1.alias
          ~receiver:contract
          ~entrypoint:"mint"
          ~arg
          client)
      signers
  in
  let* res = Rpc.produce_block sequencer in
  (match res with
  | Ok _ -> ()
  | Error _ -> Test.fail "produce_block after mint failed") ;
  let* () = Lwt_unix.sleep 0.5 in

  (* Convert each lane's transfer argument to JSON-Micheline once, at
     setup time. [batch_calls] needs a [JSON.u] (the Operation_core
     manager API); doing the conversion here keeps the hot path free of
     [octez-client] subprocesses. *)
  let* lanes_with_arg =
    Lwt_list.map_s
      (fun ((signer : Account.key), to_pkh) ->
        let arg_str =
          transfer_arg_str
            ~from_:signer.public_key_hash
            ~to_:to_pkh
            ~value:transfer_value
        in
        let* arg = Client.convert_data_to_json ~data:arg_str client in
        return (signer, to_pkh, arg))
      lanes
  in

  Log.report "Estimating gas for one call to %s" contract ;
  let (estimate_signer : Account.key), estimate_to, _ =
    List.hd lanes_with_arg
  in
  let estimate_arg =
    transfer_arg_str
      ~from_:estimate_signer.public_key_hash
      ~to_:estimate_to
      ~value:transfer_value
  in
  let* milligas =
    Tezlink_utils.estimate_consumed_milligas
      ~client
      ~endpoint
      ~sequencer
      ~giver:estimate_signer.alias
      ~receiver:contract
      ~entrypoint:"transfer"
      ~arg:estimate_arg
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

  (* Pull baselines *after* the gas-estimate call, since that call
     already incremented [estimate_signer]'s counter. *)
  let* baselines =
    Lwt_list.map_s
      (fun (signer, _to, arg) ->
        let* c =
          Tezlink_utils.get_counter
            ~tezlink_endpoint
            ~pkh:(signer : Account.key).public_key_hash
            ()
        in
        return (signer, arg, c))
      lanes_with_arg
  in

  let expected =
    List.map
      (fun ((signer : Account.key), _arg, baseline) ->
        (signer.public_key_hash, baseline + (iterations * batch_size), baseline))
      baselines
  in

  let* initial_branch = Tezlink_utils.get_branch client in
  let branch_ref = ref initial_branch in

  let* _result, visited_levels =
    Tezlink_utils.monitor_michelson_gasometer
      ~sequencer
      ~tezlink_endpoint
      ~client
    @@ fun () ->
    let signer_baselines = baselines in
    Lwt_list.iter_s
      (fun iteration ->
        Log.report "Iteration %d (%d lane(s))" iteration (List.length signers) ;
        let* () =
          if iteration > 1 && iteration mod 20 = 0 then (
            let* b = Tezlink_utils.get_branch client in
            branch_ref := b ;
            unit)
          else unit
        in
        let* () =
          Lwt_list.iter_p
            (fun ((signer : Account.key), arg, baseline) ->
              let counter = baseline + ((iteration - 1) * batch_size) + 1 in
              Tezlink_utils.batch_calls
                ~client
                ~tezlink_endpoint
                ~branch:!branch_ref
                ~counter
                ~signer
                ~receiver:contract
                ~entrypoint:"transfer"
                ~arg
                ~gas_limit
                ~fee:15_000
                ~batch_size
                ())
            signer_baselines
        in
        let iteration_expected =
          List.map
            (fun ((signer : Account.key), _arg, baseline) ->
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
  let* _confirmed, _dropped =
    Tezlink_utils.confirm_counters ~tezlink_endpoint ~expected ()
  in
  if parameters.check_success then
    Tezlink_utils.check_levels_applied ~client ~endpoint visited_levels
  else unit

let register () = test_capacity ()
