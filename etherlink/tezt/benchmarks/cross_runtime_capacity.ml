(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Michelson runtime capacity benchmark (cross-runtime)
   Invocation:   dune exec etherlink/tezt/benchmarks/main.exe -- \
                   --file cross_runtime_capacity.ml [opts]
   Subject:      Runs ERC-20 [transfer]s on the EVM runtime and FA
                 [transfer]s on the Michelson runtime in the SAME
                 sandbox, in the SAME blocks, to derive an empirical
                 scaling factor between EVM gas and Michelson gas units.

                 Setup phases (contract deployment, token
                 deposits/mints, gas estimates) happen outside the
                 measured monitor, so only the steady-state transfer
                 loop contributes to the per-block gas ratios.
*)

(* [Tezt_tezos.Account] (the L1 / Michelson account API) is shadowed by
   [Floodgate_lib.Account] (the EVM-side keypair API) below. Alias the
   former under [Tz_account] so we can still reach
   [generate_new_key]/[key]/[secret_key] for the Michelson lane signers. *)
module Tz_account = Tezt_tezos.Account
open Tezt_etherlink
open Etherlink_benchmark_lib
open Benchmark_utils
open Floodgate_lib
open Evm_node_lib_dev_encoding

let alias = "cross_runtime_capacity"

(* Per-lane FA balance minted into the [ledger] of every FA contract
   before the measured loop. Picked large enough that even a long run
   never approaches the per-lane balance. *)
let initial_balance = 1_000_000_000_000

let transfer_value = 1

(* FA origination storage with the ledger pre-populated: every account in
   [ledger_pkhs] starts with [balance] tokens, so the measured loop can
   [transfer] immediately, with no separate mint phase. Michelson requires
   big_map [Elt] entries in strictly ascending key order; for implicit
   accounts that order is [Public_key_hash.compare] — the comparison the
   protocol uses on Michelson [address] keys — which the base58 string
   order does not match, hence the explicit sort. *)
let build_initial_fa_storage ~admin ~ledger_pkhs ~balance =
  let module Pkh = Tezos_crypto.Signature.Public_key_hash in
  let sorted =
    List.sort
      (fun a b -> Pkh.compare (Pkh.of_b58check_exn a) (Pkh.of_b58check_exn b))
      ledger_pkhs
  in
  let ledger =
    String.concat
      " ; "
      (List.map (fun pkh -> sf "Elt %S (Pair %d {})" pkh balance) sorted)
  in
  let total_supply = balance * List.length sorted in
  sf "Pair { %s } (Pair %S (Pair False %d))" ledger admin total_supply

let transfer_arg_str ~from_ ~to_ ~value =
  sf "Pair %S (Pair %S %d)" from_ to_ value

(* Spin up a sandbox running BOTH the EVM and the Michelson runtimes.
   Both bootstrap-account lists are passed to the kernel installer so
   that the EVM senders AND the Michelson lane signers are pre-funded
   and pre-revealed at genesis. *)
let init_dual_sandbox ~tez_bootstrap_accounts ~eth_bootstrap_accounts =
  let* sequencer =
    Test_helpers.init_sequencer_sandbox
      ~with_runtimes:[Tezos]
      ~tez_bootstrap_accounts
      ~eth_bootstrap_accounts
      ~maximum_gas_per_transaction:1_000_000_000L
      ~michelson_hard_gas_limit_per_block:1_000_000_000
      ~minimum_base_fee_per_gas:Wei.one
        (* The hot loop injects up to [lanes] FA-transfer ops per signer,
           all sharing that signer's source; the default per-source
           tx-pool cap (1) would reject everything after the first. *)
      ~tx_queue_tx_per_addr_limit:100_000
      ()
  in
  let* client =
    Client.init ~endpoint:(Tezlink_utils.tezlink_endpoint sequencer) ()
  in
  return (sequencer, client)

(* Start the Floodgate-side machinery (Tx_queue + blueprint follower +
   tx_queue_beacon) so that the EVM-side helpers
   [Benchmark_utils.deploy_contracts], [Benchmark_utils.call] and
   [evm_node_capacity.account_step] work. Mirrors lines ~200–243 of
   [evm_node_capacity.ml]. Returns the [Network_info] handle plus
   cancellable promises for the two background loops. *)
let start_evm_pipeline ~sequencer ~accounts =
  let* floodgate_accounts = floodgate_accounts sequencer accounts in
  let endpoint = Evm_node.endpoint sequencer |> Uri.of_string in
  let*? infos =
    Network_info.fetch ~rpc_endpoint:endpoint ~base_fee_factor:100.
  in
  let max_size = 999_999 in
  let tx_per_addr_limit = Int64.of_int 999_999 in
  let max_transaction_batch_length = Some 300 in
  let max_lifespan_s = int_of_float parameters.timeout in
  let tx_queue_config : Evm_node_config.Configuration.tx_queue =
    {max_size; max_transaction_batch_length; max_lifespan_s; tx_per_addr_limit}
  in
  let*? () =
    Evm_node_lib_dev.Tx_queue.start
      ~config:tx_queue_config
      ~keep_alive:true
      ~timeout:parameters.timeout
      ~start_injector_worker:true
      ()
  in
  let* () = Floodgate_events.is_ready infos.chain_id infos.base_fee_per_gas in
  let follower =
    Floodgate.start_blueprint_follower
      ~relay_endpoint:endpoint
      ~rpc_endpoint:endpoint
      ()
  in
  let tx_queue_beacon =
    Evm_node_lib_dev.Tx_queue.tx_queue_beacon
      ~evm_node_endpoint:(Rpc endpoint)
      ~tick_interval:0.1
  in
  return (floodgate_accounts, infos, follower, tx_queue_beacon)

(* Issue one ERC-20 [transfer] from [sender] to [dest] on [contract]. Mirrors
   [Evm_node_capacity.account_step] but kept inline here so we don't
   depend on that test module. *)
let evm_transfer_step ~infos ~rpc_node ~gas_limit ~contract ~nonce
    ~(sender : Account.t) ~value ~(dest : Account.t) =
  let* _ =
    call
      infos
      rpc_node
      contract
      ~gas_limit
      sender
      ~nonce
      ~name:"transfer"
      [`address; `uint 256]
      [`address (Account.address dest); `int (Z.of_int value)]
  in
  unit

(* Estimate the per-call EVM gas limit for one ERC-20 transfer. Same
   shape as [Evm_node_capacity.transfer_gas_limit]. *)
let evm_transfer_gas_limit ~infos ~rpc_node ~accounts contract =
  let sender = accounts.(0) in
  let dest = accounts.(1 mod Array.length accounts) in
  let rpc_endpoint = Evm_node.endpoint rpc_node |> Uri.of_string in
  let data =
    Efunc_core.Evm.encode
      ~name:"transfer"
      [`address; `uint 256]
      [`address (Account.address dest); `int (Z.of_int 1000)]
  in
  let data = Ethereum_types.hash_of_string (data :> string) in
  let*? gas_limit =
    Network_info.get_gas_limit
      ~rpc_endpoint
      ~base_fee_per_gas:infos.Network_info.base_fee_per_gas
      ~from:(Account.address_et sender)
      ~to_:(Address (Hex contract))
      ~data
      ~value:Z.zero
      ()
  in
  return gas_limit

(* EVM-side deposit: mint 1_000_000 tokens to every EVM sender on every
   ERC-20. Counterpart of [Evm_node_capacity.deposits]. Not measured. *)
let evm_deposits ~infos ~rpc_node ~accounts erc20s =
  Log.report
    "Depositing EVM tokens to %d ERC-20 contract(s)"
    (List.length erc20s) ;
  let f () =
    Lwt_list.iter_p
      (fun (account : Account.t) ->
        let nonce = account.Account.nonce in
        Lwt_list.iteri_p
          (fun i contract ->
            let nonce = Z.add nonce (Z.of_int i) in
            let* _ =
              call
                infos
                rpc_node
                contract
                ~gas_limit:Z.(of_int 1_000_000)
                account
                ~nonce
                ~value:(Z.of_int 1_000_000)
                []
                []
            in
            unit)
          erc20s)
      (Array.to_list accounts)
  in
  wait_for_application rpc_node f

(* Print the final per-runtime capacities + the cross-runtime scaling
   factor summary. *)
let log_report (summary : Tezlink_utils.cross_runtime_summary) =
  let open Tezlink_utils in
  Log.report
    "%d non-trivial block(s); evm %a gas, michelson %a gas"
    (List.length summary.blocks)
    Z.pp_print
    summary.evm.total_gas
    Z.pp_print
    summary.michelson.total_gas ;
  Log.report
    "[EVM]       median %.3f MGas/s, p90 %.3f MGas/s, wall %.3f MGas/s"
    summary.evm.median_mgas_sec
    summary.evm.p90_mgas_sec
    summary.evm.wall_mgas_sec ;
  Log.report
    "[Michelson] median %.3f MGas/s, p90 %.3f MGas/s, wall %.3f MGas/s"
    summary.michelson.median_mgas_sec
    summary.michelson.p90_mgas_sec
    summary.michelson.wall_mgas_sec ;
  if summary.ratio_n_samples = 0 then
    Log.report
      "No blocks carried both runtimes; cannot derive an empirical scaling \
       factor."
  else (
    Log.report
      "Scaling factor (evm_gas / michelson_gas) across %d block(s) carrying \
       both runtimes:"
      summary.ratio_n_samples ;
    Log.report
      "  median %.3f, p90 %.3f, mean %.3f, min %.3f, max %.3f"
      summary.ratio_median
      summary.ratio_p90
      summary.ratio_mean
      summary.ratio_min
      summary.ratio_max) ;
  if summary.single_runtime_blocks > 0 then
    Log.warn
      "%d non-trivial block(s) carried only one runtime and were excluded from \
       the ratio."
      summary.single_runtime_blocks

let test_capacity () =
  Test.register
    ~__FILE__
    ~title:"Capacity of EVM vs Michelson runtimes (cross-runtime)"
    ~tags:
      [
        "benchmark";
        "ci_disabled";
        "michelson";
        "tezlink";
        "evm";
        "capacity";
        "cross_runtime";
        "scaling";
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
        "cross_runtime_capacity runs in Manual block-production mode only (use \
         -T manual:T)") ;
  let nb_accounts = Option.value parameters.accounts ~default:5 in
  let nb_contracts = Option.value parameters.contracts ~default:1 in

  (* Fresh Michelson lane signers — pre-funded + pre-revealed at
     genesis (same pattern as fa_transfer.ml). *)
  let tez_lanes =
    List.init nb_accounts (fun i ->
        Tz_account.generate_new_key
          ~algo:Tezos_crypto.Signature.Ed25519
          ~alias:(sf "xr_tez_lane_%d" i))
  in
  let bootstrap1 = Constant.bootstrap1 in

  (* Fresh EVM senders — same convention as evm_node_capacity.ml. *)
  let eth_accounts = Eth_account.accounts nb_accounts in
  let eth_bootstrap_accounts =
    Array.to_list eth_accounts |> List.map (fun a -> a.Eth_account.address)
  in

  let* sequencer, client =
    init_dual_sandbox
      ~tez_bootstrap_accounts:(bootstrap1 :: tez_lanes)
      ~eth_bootstrap_accounts
  in
  let tezlink_endpoint = Tezlink_utils.tezlink_foreign_endpoint sequencer in
  let endpoint = Client.Foreign_endpoint tezlink_endpoint in

  (* Make sure at least one block past genesis exists, so subsequent
     RPCs see a head. *)
  let* _ = Rpc.produce_block sequencer in

  (* Register every lane signer's secret key with the client (the EVM
     accounts are managed by Floodgate, not the Tezlink client). *)
  let* () =
    Lwt_list.iter_s
      (fun (s : Tz_account.key) ->
        Client.import_secret_key client s.secret_key ~alias:s.alias)
      tez_lanes
  in

  (* Start the Floodgate Tx_queue + blueprint follower so the EVM
     helpers ([call], [deploy_contracts], …) can talk to the node. *)
  Log.report "Starting EVM pipeline (Tx_queue + blueprint follower)" ;
  let* evm_accounts, infos, follower, tx_queue_beacon =
    start_evm_pipeline ~sequencer ~accounts:eth_accounts
  in

  (* Deploy [nb_contracts] ERC-20 contracts in parallel. Not measured. *)
  Log.report "Deploying %d ERC-20 contract(s)" nb_contracts ;
  let* erc20s =
    deploy_contracts
      ~rpc_node:sequencer
      infos
      ~sequencer
      evm_accounts
      `ERC20
      nb_contracts
  in
  Log.info "%d ERC-20 contracts deployed" (List.length erc20s) ;

  (* Originate [nb_contracts] FA contracts, each with its ledger
     pre-populated so every lane signer holds [initial_balance] (no
     separate mint phase). One block per origination because
     [Client.originate_contract] uses [--wait none] and the client
     computes the contract address from the source's confirmed counter —
     without a block between successive originations, all of them would
     resolve to the same [KT1] address and the second [originate_contract]
     would fail with an alias collision. *)
  Log.report "Originating %d FA contract(s)" nb_contracts ;
  let fa_code = Contracts.Michelson.fa () in
  let fa_ledger_pkhs =
    List.map (fun (s : Tz_account.key) -> s.public_key_hash) tez_lanes
  in
  let* fa_contracts =
    Lwt_list.mapi_s
      (fun i () ->
        let* kt1 =
          Tezlink_utils.originate_contract
            ~client
            ~endpoint
            ~src:bootstrap1.alias
            ~alias:(sf "%s_fa_%d" alias i)
            ~code:fa_code
            ~init:
              (build_initial_fa_storage
                 ~admin:bootstrap1.public_key_hash
                 ~ledger_pkhs:fa_ledger_pkhs
                 ~balance:initial_balance)
              (* Pre-populating the ledger burns storage proportional to
                 the lane count; budget generously. *)
            ~burn_cap:(Tez.of_int 1000)
            ()
        in
        let* res = Rpc.produce_block sequencer in
        (match res with
        | Ok _ -> ()
        | Error _ -> Test.fail "produce_block after FA origination %d failed" i) ;
        let* () = Lwt_unix.sleep 0.2 in
        return kt1)
      (List.init nb_contracts (fun _ -> ()))
  in
  Log.info "%d FA contracts originated" (List.length fa_contracts) ;

  (* EVM deposit phase — mint 1_000_000 tokens to every EVM sender on
     every ERC-20. Not measured. (FA balances are pre-populated at
     origination, so there is no FA mint phase here.) *)
  let* () =
    evm_deposits ~infos ~rpc_node:sequencer ~accounts:evm_accounts erc20s
  in

  (* Pre-compute per-(lane, fa_contract) JSON-Micheline transfer arg.
     Same rationale as fa_transfer.ml: convert once at setup so the
     hot path is octez-client-free. Destination rotates within the
     lane ring. *)
  let lanes_arr = Array.of_list tez_lanes in
  let* fa_lane_args =
    Lwt_list.map_s
      (fun fa_contract ->
        let* args =
          Lwt_list.mapi_s
            (fun i (signer : Tz_account.key) ->
              let to_ = lanes_arr.((i + 1) mod nb_accounts) in
              let arg_str =
                transfer_arg_str
                  ~from_:signer.public_key_hash
                  ~to_:to_.Tz_account.public_key_hash
                  ~value:transfer_value
              in
              let* arg = Client.convert_data_to_json ~data:arg_str client in
              return (signer, arg))
            tez_lanes
        in
        return (fa_contract, args))
      fa_contracts
  in

  (* Gas estimates — one EVM transfer + one FA transfer. Not measured. *)
  Log.report "Estimating gas limits" ;
  let* evm_gas_limit =
    evm_transfer_gas_limit
      ~infos
      ~rpc_node:sequencer
      ~accounts:evm_accounts
      (List.hd erc20s)
  in
  Log.info "EVM transfer gas limit: %a" Z.pp_print evm_gas_limit ;
  let (estimate_signer : Tz_account.key) = List.hd tez_lanes in
  let estimate_to = lanes_arr.(1 mod nb_accounts).Tz_account.public_key_hash in
  let estimate_arg =
    transfer_arg_str
      ~from_:estimate_signer.public_key_hash
      ~to_:estimate_to
      ~value:transfer_value
  in
  let* fa_milligas =
    Tezlink_utils.estimate_consumed_milligas
      ~client
      ~endpoint
      ~sequencer
      ~giver:estimate_signer.alias
      ~receiver:(List.hd fa_contracts)
      ~entrypoint:"transfer"
      ~arg:estimate_arg
      ~drive_block:true
      ()
  in
  let fa_gas = (fa_milligas + 999) / 1000 in
  let fa_gas_limit = fa_gas + 100 in
  Log.info
    "FA transfer cost: %d milligas (%d gas); using gas_limit=%d"
    fa_milligas
    fa_gas
    fa_gas_limit ;

  let lanes = parameters.lanes in
  let iterations = parameters.iterations in
  Log.report
    "Running %d iterations: each block carries %d EVM transfer(s) + %d FA \
     transfer(s)"
    iterations
    (nb_accounts * nb_contracts)
    (nb_accounts * nb_contracts * lanes) ;

  (* Snapshot pre-loop FA counters, after the gas-estimate call
     (which advanced [estimate_signer]'s counter). *)
  let* fa_baselines =
    Lwt_list.map_s
      (fun (signer : Tz_account.key) ->
        let* c =
          Tezlink_utils.get_counter
            ~tezlink_endpoint
            ~pkh:signer.public_key_hash
            ()
        in
        return (signer, c))
      tez_lanes
  in
  (* The FA hot path issues one batch per (lane, fa_contract) per
     iteration. For a given lane, [nb_contracts] batches are injected
     under the same source per iteration, each [lanes] contents
     wide. Counter math accounts for both. *)
  let total_fa_batches_per_iter = nb_contracts in
  let fa_expected_at iteration =
    List.map
      (fun ((signer : Tz_account.key), baseline) ->
        ( signer.public_key_hash,
          baseline + (iteration * total_fa_batches_per_iter * lanes),
          baseline + ((iteration - 1) * total_fa_batches_per_iter * lanes) ))
      fa_baselines
  in

  let* initial_branch = Tezlink_utils.get_branch client in
  let branch_ref = ref initial_branch in

  let* (), summary, _visited_levels =
    (* Report the durable-storage host-function calls performed over the whole
       cross-runtime loop (both the EVM and Michelson runtimes share the same
       WASM kernel and bump the same [octez_evm_node_host_function_calls]
       metric), like the single-runtime capacity benchmarks. *)
    with_collect_host_function_metrics sequencer @@ fun () ->
    Tezlink_utils.monitor_cross_runtime_gasometer ~sequencer @@ fun () ->
    Lwt_list.iter_s
      (fun iteration ->
        Log.report "Iteration %d" iteration ;
        let* () =
          if iteration > 1 && iteration mod 20 = 0 then (
            let* b = Tezlink_utils.get_branch client in
            branch_ref := b ;
            unit)
          else unit
        in
        (* Issue both halves in parallel.
           [fa_step] does HTTP injection only (returns immediately
           after the RPC) — the FA contents are then mined when the
           next block is produced.
           [evm_step] queues EVM transactions via Floodgate's
           [Tx_queue]; each [call] only completes once its tx is
           [`Confirmed] / [`Refused] / [`Dropped]. We therefore drive
           block production *during* both halves via
           [Benchmark_utils.wait_for_application], which loops
           [produce_block] until the EVM side has drained. The FA
           side's mempool contents ride along in those blocks, so a
           single [wait_for_application] step produces one or more
           per-block [blueprint_application.v0] events with both
           runtimes' gas accounted. *)
        let fa_step () =
          (* For each FA contract, fan out across lanes; one batch per
             (lane, contract). Per-lane counter advances by
             [lanes] per contract, so across contracts within an
             iteration the counter for lane L grows by
             [nb_contracts × lanes]. *)
          Lwt_list.iteri_p
            (fun contract_index (_fa_contract, lane_args) ->
              Lwt_list.iter_p
                (fun ((signer : Tz_account.key), arg) ->
                  let baseline =
                    List.assoc
                      signer.public_key_hash
                      (List.map
                         (fun ((s : Tz_account.key), b) ->
                           (s.public_key_hash, b))
                         fa_baselines)
                  in
                  let counter =
                    baseline
                    + ((iteration - 1) * total_fa_batches_per_iter * lanes)
                    + (contract_index * lanes) + 1
                  in
                  let fa_contract =
                    fst (List.nth fa_lane_args contract_index)
                  in
                  Tezlink_utils.batch_calls
                    ~client
                    ~tezlink_endpoint
                    ~branch:!branch_ref
                    ~counter
                    ~signer
                    ~receiver:fa_contract
                    ~entrypoint:"transfer"
                    ~arg
                    ~gas_limit:fa_gas_limit
                      (* Fee must cover per-gas base fee; sandbox + Tezos
                         runtime uses ~0.01 mutez/gas, so ~10k mutez per
                         ~1M-gas call. *)
                    ~fee:((fa_gas_limit / 100) + 1_000)
                    ~lanes
                    ())
                lane_args)
            fa_lane_args
        in
        let evm_step () =
          Lwt_list.iteri_p
            (fun sender_idx (sender : Account.t) ->
              let dest =
                evm_accounts.((sender_idx + 1) mod Array.length evm_accounts)
              in
              let nonce = sender.nonce in
              Lwt_list.iteri_p
                (fun i contract ->
                  let nonce = Z.add nonce (Z.of_int i) in
                  evm_transfer_step
                    ~infos
                    ~rpc_node:sequencer
                    ~gas_limit:evm_gas_limit
                    ~contract
                    ~nonce
                    ~sender
                    ~value:(iteration + i)
                    ~dest)
                erc20s)
            (Array.to_list evm_accounts)
        in
        let step_f () = Lwt.join [fa_step (); evm_step ()] in
        let* () = wait_for_application sequencer step_f in
        let* _ =
          Tezlink_utils.confirm_counters
            ~tezlink_endpoint
            ~expected:(fa_expected_at iteration)
            ()
        in
        unit)
      (List.init iterations succ)
  in
  log_report summary ;

  (* Tear down EVM background loops. *)
  Lwt.cancel follower ;
  Lwt.cancel tx_queue_beacon ;
  let*? () = Evm_node_lib_dev.Tx_queue.shutdown () in
  unit

let register () = test_capacity ()
