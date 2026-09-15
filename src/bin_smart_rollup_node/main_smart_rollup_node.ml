(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2023 Nomadic Labs, <contact@nomadic-labs.com>               *)
(* Copyright (c) 2023 Trili Tech, <contact@trili.tech>                       *)
(* Copyright (c) 2023 Functori, <contact@functori.com>                       *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

include Cli.Binary_dependent_args (struct
  let binary_name = "smart rollup node"
end)

let group =
  {
    Tezos_clic.name = "sc_rollup.node";
    title = "Commands related to the smart rollup node.";
  }

let config_init_command =
  let open Lwt_result_syntax in
  let open Tezos_clic in
  let open Cli in
  command
    ~group
    ~desc:"Configure the smart rollup node."
    (merge_options
       (args24
          force_switch
          data_dir_arg
          config_file_arg
          rpc_addr_arg
          rpc_port_arg
          acl_override_arg
          metrics_addr_arg
          enable_performance_metrics_arg
          disable_performance_metrics_arg
          loser_mode_arg
          reconnection_delay_arg
          dal_node_endpoint_arg
          pre_images_endpoint_arg
          injector_retention_period_arg
          injector_attempts_arg
          injection_ttl_arg
          index_buffer_size_arg
          index_buffer_size_arg
          log_kernel_debug_arg
          log_kernel_debug_file_arg
          boot_sector_file_arg
          no_degraded_arg
          gc_frequency_arg
          history_mode_arg)
       (args9
          cors_allowed_origins_arg
          cors_allowed_headers_arg
          bail_on_disagree_switch
          commit_on_arg
          unsafe_disable_wasm_kernel_checks_switch
          slow_vm_fallback_switch
          profiling_arg
          etherlink_switch
          l1_monitor_finalized_switch))
    (prefix "init" @@ mode_param
    @@ prefixes ["config"; "for"]
    @@ sc_rollup_address_param
    @@ prefixes ["with"; "operators"]
    @@ seq_of_param @@ operator_param)
    (fun ( ( force,
             data_dir,
             config_file,
             rpc_addr,
             rpc_port,
             acl_override,
             metrics_addr,
             enable_performance_metrics,
             disable_performance_metrics,
             loser_mode,
             reconnection_delay,
             dal_node_endpoint,
             pre_images_endpoint,
             injector_retention_period,
             injector_attempts,
             injection_ttl,
             index_buffer_size,
             irmin_cache_size,
             log_kernel_debug,
             log_kernel_debug_file,
             boot_sector_file,
             no_degraded,
             gc_frequency,
             history_mode ),
           ( allowed_origins,
             allowed_headers,
             bail_on_disagree,
             commit_on,
             unsafe_disable_wasm_kernel_checks,
             slow_vm_fallback,
             profiling,
             force_etherlink,
             l1_monitor_finalized ) )
         mode
         sc_rollup_address
         operators
         cctxt
       ->
      let* () =
        when_ (enable_performance_metrics && disable_performance_metrics)
        @@ fun () ->
        failwith
          "Cannot use both --enable-performance-metrics and \
           --disable-performance-metrics"
      in
      let* config =
        Configuration.Cli.configuration_from_args
          ~rpc_addr
          ~rpc_port
          ~acl_override
          ~metrics_addr
          ~disable_performance_metrics
          ~loser_mode
          ~reconnection_delay
          ~dal_node_endpoint
          ~pre_images_endpoint
          ~injector_retention_period
          ~injector_attempts
          ~injection_ttl
          ~mode
          ~sc_rollup_address
          ~boot_sector_file
          ~operators
          ~index_buffer_size
          ~irmin_cache_size
          ~log_kernel_debug
          ~log_kernel_debug_file
          ~unsafe_disable_wasm_kernel_checks
          ~no_degraded
          ~gc_frequency
          ~history_mode
          ~allowed_origins
          ~allowed_headers
          ~apply_unsafe_patches:false
          ~bail_on_disagree
          ~slow_vm_fallback
          ~commit_on
          ~profiling
          ~force_etherlink
          ~l1_monitor_finalized
      in
      let config_file = Configuration.config_filename ~data_dir config_file in
      let* () = Configuration.save ~force ~config_file config in
      let*! () =
        cctxt#message
          "Smart rollup node configuration written in %s"
          config_file
      in
      return_unit)

let legacy_run_command =
  let open Tezos_clic in
  let open Lwt_result_syntax in
  let open Cli in
  command
    ~group
    ~desc:"Run the rollup node daemon (deprecated)."
    (merge_options
       (args12
          data_dir_arg
          config_file_arg
          mode_arg
          sc_rollup_address_arg
          etherlink_switch
          rpc_addr_arg
          rpc_port_arg
          acl_override_arg
          metrics_addr_arg
          enable_performance_metrics_arg
          disable_performance_metrics_arg
          l1_monitor_finalized_switch)
       (args23
          loser_mode_arg
          reconnection_delay_arg
          dal_node_endpoint_arg
          pre_images_endpoint_arg
          injector_retention_period_arg
          injector_attempts_arg
          injection_ttl_arg
          index_buffer_size_arg
          index_buffer_size_arg
          log_kernel_debug_arg
          log_kernel_debug_file_arg
          boot_sector_file_arg
          no_degraded_arg
          gc_frequency_arg
          history_mode_arg
          cors_allowed_origins_arg
          cors_allowed_headers_arg
          apply_unsafe_patches_switch
          bail_on_disagree_switch
          commit_on_arg
          unsafe_disable_wasm_kernel_checks_switch
          slow_vm_fallback_switch
          profiling_arg))
    (prefixes ["run"] @@ stop)
    (fun ( ( data_dir,
             config_file,
             mode,
             sc_rollup_address,
             force_etherlink,
             rpc_addr,
             rpc_port,
             acl_override,
             metrics_addr,
             enable_performance_metrics,
             disable_performance_metrics,
             l1_monitor_finalized ),
           ( loser_mode,
             reconnection_delay,
             dal_node_endpoint,
             pre_images_endpoint,
             injector_retention_period,
             injector_attempts,
             injection_ttl,
             index_buffer_size,
             irmin_cache_size,
             log_kernel_debug,
             log_kernel_debug_file,
             boot_sector_file,
             no_degraded,
             gc_frequency,
             history_mode,
             allowed_origins,
             allowed_headers,
             apply_unsafe_patches,
             bail_on_disagree,
             commit_on,
             unsafe_disable_wasm_kernel_checks,
             slow_vm_fallback,
             profiling ) )
         cctxt
       ->
      let* () =
        when_ (enable_performance_metrics && disable_performance_metrics)
        @@ fun () ->
        failwith
          "Cannot use both --enable-performance-metrics and \
           --disable-performance-metrics"
      in
      let config_file = Configuration.config_filename ~data_dir config_file in
      let* configuration =
        Configuration.Cli.create_or_read_config
          ~config_file
          ~rpc_addr
          ~rpc_port
          ~acl_override
          ~metrics_addr
          ~disable_performance_metrics
          ~loser_mode
          ~reconnection_delay
          ~dal_node_endpoint
          ~pre_images_endpoint
          ~injector_retention_period
          ~injector_attempts
          ~injection_ttl
          ~mode
          ~sc_rollup_address
          ~boot_sector_file
          ~operators:[]
          ~index_buffer_size
          ~irmin_cache_size
          ~log_kernel_debug
          ~log_kernel_debug_file
          ~unsafe_disable_wasm_kernel_checks
          ~no_degraded
          ~gc_frequency
          ~history_mode
          ~allowed_origins
          ~allowed_headers
          ~apply_unsafe_patches
          ~bail_on_disagree
          ~slow_vm_fallback
          ~commit_on
          ~profiling
          ~force_etherlink
          ~l1_monitor_finalized
      in
      Rollup_node_daemon.run
        ~data_dir
        ~irmin_cache_size:Configuration.default_irmin_cache_size
        configuration
        cctxt)

let run_command =
  let open Tezos_clic in
  let open Lwt_result_syntax in
  let open Cli in
  command
    ~group
    ~desc:
      "Run the rollup node daemon. Arguments overwrite values provided in the \
       configuration file."
    (merge_options
       (args14
          data_dir_arg
          config_file_arg
          rpc_addr_arg
          rpc_port_arg
          acl_override_arg
          etherlink_switch
          metrics_addr_arg
          enable_performance_metrics_arg
          disable_performance_metrics_arg
          loser_mode_arg
          l1_monitor_finalized_switch
          reconnection_delay_arg
          dal_node_endpoint_arg
          pre_images_endpoint_arg)
       (args19
          injector_retention_period_arg
          injector_attempts_arg
          injection_ttl_arg
          index_buffer_size_arg
          irmin_cache_size_arg
          log_kernel_debug_arg
          log_kernel_debug_file_arg
          boot_sector_file_arg
          no_degraded_arg
          gc_frequency_arg
          history_mode_arg
          cors_allowed_origins_arg
          cors_allowed_headers_arg
          apply_unsafe_patches_switch
          bail_on_disagree_switch
          commit_on_arg
          unsafe_disable_wasm_kernel_checks_switch
          slow_vm_fallback_switch
          profiling_arg))
    (prefixes ["run"] @@ mode_param @@ prefixes ["for"]
   @@ sc_rollup_address_param
    @@ prefixes ["with"; "operators"]
    @@ seq_of_param @@ operator_param)
    (fun ( ( data_dir,
             config_file,
             rpc_addr,
             rpc_port,
             acl_override,
             force_etherlink,
             metrics_addr,
             enable_performance_metrics,
             disable_performance_metrics,
             loser_mode,
             l1_monitor_finalized,
             reconnection_delay,
             dal_node_endpoint,
             pre_images_endpoint ),
           ( injector_retention_period,
             injector_attempts,
             injection_ttl,
             index_buffer_size,
             irmin_cache_size,
             log_kernel_debug,
             log_kernel_debug_file,
             boot_sector_file,
             no_degraded,
             gc_frequency,
             history_mode,
             allowed_origins,
             allowed_headers,
             apply_unsafe_patches,
             bail_on_disagree,
             commit_on,
             unsafe_disable_wasm_kernel_checks,
             slow_vm_fallback,
             profiling ) )
         mode
         sc_rollup_address
         operators
         cctxt
       ->
      let* () =
        when_ (enable_performance_metrics && disable_performance_metrics)
        @@ fun () ->
        failwith
          "Cannot use both --enable-performance-metrics and \
           --disable-performance-metrics"
      in
      let config_file = Configuration.config_filename ~data_dir config_file in
      let* configuration =
        Configuration.Cli.create_or_read_config
          ~config_file
          ~rpc_addr
          ~rpc_port
          ~acl_override
          ~metrics_addr
          ~disable_performance_metrics
          ~loser_mode
          ~reconnection_delay
          ~dal_node_endpoint
          ~pre_images_endpoint
          ~injector_retention_period
          ~injector_attempts
          ~injection_ttl
          ~mode:(Some mode)
          ~sc_rollup_address:(Some sc_rollup_address)
          ~operators
          ~index_buffer_size
          ~irmin_cache_size
          ~log_kernel_debug
          ~log_kernel_debug_file
          ~unsafe_disable_wasm_kernel_checks
          ~boot_sector_file
          ~no_degraded
          ~gc_frequency
          ~history_mode
          ~allowed_origins
          ~allowed_headers
          ~apply_unsafe_patches
          ~bail_on_disagree
          ~slow_vm_fallback
          ~commit_on
          ~profiling
          ~force_etherlink
          ~l1_monitor_finalized
      in
      Rollup_node_daemon.run
        ~data_dir
        ~irmin_cache_size:Configuration.default_irmin_cache_size
        configuration
        cctxt)

(* Sandbox mode: the node runs against a mock Layer 1 served by the node
   itself on a second port. See [Mock_l1], [Mock_l1_rpc] and
   [Mock_l1_plugin]. *)

let default_sandbox_rollup_address =
  Octez_smart_rollup.Address.of_b58check_exn
    "sr163Lv22CdE8QagCwf48PWDTquk6isQwv57"

let pvm_kind_arg =
  Tezos_clic.default_arg
    ~long:"pvm-kind"
    ~placeholder:"kind"
    ~doc:
      "Kind of the PVM of the sandbox rollup (arith, wasm_2_0_0 or riscv). \
       Only used when the mock Layer 1 chain is created."
    ~default:"wasm_2_0_0"
    (Tezos_clic.parameter (fun (cctxt : Client_context.full) s ->
         match Octez_smart_rollup.Kind.of_string s with
         | Some kind -> Lwt_result.return kind
         | None -> cctxt#error "Invalid PVM kind %s" s))

let mock_l1_port_arg =
  Tezos_clic.arg
    ~long:"mock-l1-port"
    ~placeholder:"port"
    ~doc:
      "Port on which the mock Layer 1 node listens (default: the RPC port plus \
       one)."
    Cli.positive_int_parameter

let block_time_arg =
  Tezos_clic.default_arg
    ~long:"block-time"
    ~placeholder:"seconds"
    ~doc:
      "Number of seconds between the timestamps of two consecutive Layer 1 \
       blocks, and between two baked blocks with --auto-bake. At least 1, \
       default 1."
    ~default:"1"
    (Tezos_clic.parameter (fun (cctxt : Client_context.full) s ->
         match Int64.of_string_opt s with
         | Some t when Compare.Int64.(t >= 1L) -> Lwt_result.return t
         | _ -> cctxt#error "Invalid block time %s, expected at least 1" s))

let auto_bake_switch =
  Tezos_clic.switch
    ~long:"auto-bake"
    ~doc:"Bake a Layer 1 block every block time, without waiting for RPCs."
    ()

let genesis_timestamp_arg =
  Tezos_clic.arg
    ~long:"genesis-timestamp"
    ~placeholder:"date"
    ~doc:
      "Timestamp (RFC 3339) of the genesis block of the mock Layer 1 chain. \
       Defaults to a fixed date, so that a chain created twice with the same \
       parameters has the same block hashes. Only used when the chain is \
       created."
    (Tezos_clic.parameter (fun (cctxt : Client_context.full) s ->
         match Time.Protocol.of_notation s with
         | Some t -> Lwt_result.return t
         | None -> cctxt#error "Invalid timestamp %s" s))

let commitment_period_arg =
  Tezos_clic.arg
    ~long:"commitment-period"
    ~placeholder:"blocks"
    ~doc:
      "Commitment period of the sandbox rollup, in blocks. Only used when the \
       mock Layer 1 chain is created."
    Cli.positive_int_parameter

let challenge_window_arg =
  Tezos_clic.arg
    ~long:"challenge-window"
    ~placeholder:"blocks"
    ~doc:
      "Challenge window of the sandbox rollup, in blocks. Only used when the \
       mock Layer 1 chain is created."
    Cli.positive_int_parameter

let sandbox_command =
  let open Tezos_clic in
  let open Lwt_result_syntax in
  command
    ~group
    ~desc:
      "Run the rollup node against a mock Layer 1 node served by the rollup \
       node itself, without any octez-node. Inbox messages are injected with \
       POST /sandbox/l1/inbox/injection and Layer 1 blocks are baked with POST \
       /sandbox/l1/bake, both on the mock Layer 1 port. A fresh data directory \
       needs --boot-sector-file."
    (merge_options
       (args9
          data_dir_arg
          rpc_addr_arg
          rpc_port_arg
          acl_override_arg
          mock_l1_port_arg
          Cli.sc_rollup_address_arg
          pvm_kind_arg
          boot_sector_file_arg
          Cli.protocol_hash_arg)
       (args14
          Cli.mode_arg
          block_time_arg
          auto_bake_switch
          genesis_timestamp_arg
          commitment_period_arg
          challenge_window_arg
          Cli.log_kernel_debug_arg
          Cli.log_kernel_debug_file_arg
          Cli.cors_allowed_origins_arg
          Cli.pre_images_endpoint_arg
          Cli.slow_vm_fallback_switch
          Cli.unsafe_disable_wasm_kernel_checks_switch
          Cli.apply_unsafe_patches_switch
          Cli.etherlink_switch))
    (prefixes ["sandbox"] @@ stop)
    (fun ( ( data_dir,
             rpc_addr,
             rpc_port,
             acl_override,
             mock_l1_port,
             sc_rollup_address,
             pvm_kind,
             boot_sector_file,
             protocol ),
           ( mode,
             block_time,
             auto_bake,
             genesis_timestamp,
             commitment_period,
             challenge_window,
             log_kernel_debug,
             log_kernel_debug_file,
             allowed_origins,
             pre_images_endpoint,
             slow_vm_fallback,
             unsafe_disable_wasm_kernel_checks,
             apply_unsafe_patches,
             force_etherlink ) )
         cctxt
       ->
      let* () =
        match mode with
        | None | Some Configuration.Observer -> return_unit
        | Some mode ->
            failwith
              "The sandbox only supports the observer mode for now, not %s."
              (Configuration.string_of_mode mode)
      in
      let* () =
        match (rpc_port, mock_l1_port) with
        | Some rpc_port, Some mock_l1_port when rpc_port = mock_l1_port ->
            failwith
              "The mock Layer 1 needs a port of its own, --rpc-port and \
               --mock-l1-port are both %d."
              rpc_port
        | _ -> return_unit
      in
      (* The chain records the rollup it was created for, so that restarting
         needs neither --rollup nor a configuration file. *)
      let* stored_params = Mock_l1.read_params ~data_dir in
      let*? sc_rollup_address =
        match (sc_rollup_address, stored_params) with
        | Some given, Some stored
          when not (Address.equal given stored.rollup_address) ->
            error_with
              "The mock Layer 1 chain in %s was created for rollup %a, it \
               cannot be run for %a."
              data_dir
              Address.pp
              stored.rollup_address
              Address.pp
              given
        | Some given, _ -> Ok (Some given)
        | None, Some stored -> Ok (Some stored.rollup_address)
        | None, None -> Ok (Some default_sandbox_rollup_address)
      in
      let config_file = Configuration.config_filename ~data_dir None in
      let* configuration =
        Configuration.Cli.create_or_read_config
          ~config_file
          ~rpc_addr
          ~rpc_port
          ~acl_override
          ~metrics_addr:None
          ~disable_performance_metrics:true
          ~loser_mode:None
          ~reconnection_delay:None
          ~dal_node_endpoint:None
          ~pre_images_endpoint
          ~injector_retention_period:None
          ~injector_attempts:None
          ~injection_ttl:None
          ~mode:(Some Configuration.Observer)
          ~sc_rollup_address
          ~boot_sector_file:None
          ~operators:[]
          ~index_buffer_size:None
          ~irmin_cache_size:None
          ~log_kernel_debug
          ~log_kernel_debug_file
          ~no_degraded:false
          ~gc_frequency:None
          ~history_mode:None
          ~allowed_origins
          ~allowed_headers:None
          ~apply_unsafe_patches
          ~unsafe_disable_wasm_kernel_checks
          ~bail_on_disagree:false
          ~slow_vm_fallback
          ~commit_on:None
          ~profiling:None
          ~force_etherlink
          ~l1_monitor_finalized:None
      in
      let protocol =
        Option.value protocol ~default:(Protocol_plugins.last_registered ())
      in
      let* genesis =
        match boot_sector_file with
        | None -> return_none
        | Some path ->
            let*! boot_sector_content =
              Tezos_stdlib_unix.Lwt_utils_unix.read_file path
            in
            let default = Mock_l1.default_constants in
            let proto_constants =
              {
                default with
                minimal_block_delay = block_time;
                sc_rollup =
                  {
                    default.sc_rollup with
                    commitment_period_in_blocks =
                      Option.value
                        commitment_period
                        ~default:default.sc_rollup.commitment_period_in_blocks;
                    challenge_window_in_blocks =
                      Option.value
                        challenge_window
                        ~default:default.sc_rollup.challenge_window_in_blocks;
                  };
              }
            in
            return_some
              {
                Mock_l1.address = configuration.sc_rollup_address;
                pvm_kind;
                boot_sector_file = path;
                boot_sector_content;
                proto = protocol;
                proto_constants;
                genesis_timestamp =
                  Option.value
                    genesis_timestamp
                    ~default:Mock_l1.default_genesis_timestamp;
              }
      in
      let* mock = Mock_l1.init ~data_dir ~block_time ?genesis () in
      let mock_l1_port =
        Option.value mock_l1_port ~default:(configuration.rpc_port + 1)
      in
      let* mock_server =
        Mock_l1_rpc.start_server
          mock
          ~rpc_addr:configuration.rpc_addr
          ~rpc_port:mock_l1_port
          ~acl:configuration.acl
          ~cors:configuration.cors
      in
      let (_ : Lwt_exit.clean_up_callback_id) =
        Lwt_exit.register_clean_up_callback ~loc:__LOC__ (fun _ ->
            Lwt.finalize
              (fun () -> Rpc_server.shutdown mock_server)
              (fun () -> Mock_l1.close mock))
      in
      let host =
        match configuration.rpc_addr with
        | "0.0.0.0" | "::" | "[::]" -> "127.0.0.1"
        | host -> host
      in
      let endpoint = Uri.make ~scheme:"http" ~host ~port:mock_l1_port () in
      let cctxt = Mock_l1_rpc.client_context cctxt ~endpoint in
      Protocol_plugins.wrap_registered (Mock_l1_plugin.wrap mock) ;
      if auto_bake then Mock_l1.start_auto_bake mock ;
      Rollup_node_daemon.run
        ~data_dir
        ~irmin_cache_size:Configuration.default_irmin_cache_size
        configuration
        cctxt)

let protocols_command =
  let open Tezos_clic in
  let open Lwt_result_syntax in
  command
    ~group
    ~desc:"Shows the protocols supported by this rollup node."
    no_options
    (prefixes ["show"; "supported"; "protocols"] @@ stop)
    (fun () (cctxt : #Client_context.full) ->
      let protocols = Protocol_plugins.registered_protocols () in
      let*! () =
        match protocols with
        | [] -> cctxt#error "No protocols supported by rollup node!"
        | _ ->
            cctxt#message
              "@[<v>%a@]"
              (Format.pp_print_list Protocol_hash.pp)
              protocols
      in
      return_unit)

(** Command to dump the rollup node metrics. *)
let dump_metrics =
  let open Tezos_clic in
  let open Lwt_result_syntax in
  command
    ~group
    ~desc:"dump the rollup node available metrics in CSV format."
    no_options
    (prefixes ["dump-metrics"] @@ stop)
    (fun () (cctxt : Client_context.full) ->
      let*! metrics =
        Prometheus.CollectorRegistry.collect Metrics.sc_rollup_node_registry
      in
      let*! () = cctxt#message "%a@." Metrics.print_csv_metrics metrics in
      return_unit)

let dump_durable_storage =
  let open Tezos_clic in
  command
    ~group
    ~desc:"dump the durable_storage."
    (args2 data_dir_arg (Tezos_client_base_unix.Client_config.block_arg ()))
    (prefixes ["dump"; "durable"; "storage"; "into"]
    @@ Cli.wasm_dump_file_param @@ stop)
    (fun (data_dir, block) file cctxt ->
      let open Lwt_result_syntax in
      let*! res =
        Wasm_2_0_0_utilities.dump_durable_storage ~block ~data_dir ~file
      in
      match res with
      | Ok () ->
          let*! () = cctxt#message "Dumped WASM PVM state to %s@." file in
          return_unit
      | Error errs -> cctxt#error "%a" pp_print_trace errs)

let patch_durable_storage =
  let open Tezos_clic in
  command
    ~group
    ~desc:
      "Patches the durable storage with an arbitrary value. This is an unsafe \
       command, it should be used for debugging only. Patched durable storage \
       is persisted and cannot be reverted."
    (args2
       data_dir_arg
       (switch
          ~long:"force"
          ~short:'f'
          ~doc:"Force patching the durable storage"
          ()))
    (prefixes ["patch"; "durable"; "storage"; "at"]
    @@ param ~name:"path" ~desc:"Durable storage path" Cli.string_parameter
    @@ prefixes ["with"]
    @@ param
         ~name:"value"
         ~desc:
           "Patched value. If prefixed by `file:`, it is interpreted a path. \
            Otherwise, it is expected to be an hexadecimal encoded value."
         Cli.hex_or_file_parameter
    @@ stop)
    (fun (data_dir, force) key value cctxt ->
      if force then
        Wasm_2_0_0_utilities.patch_durable_storage ~data_dir ~key ~value
      else
        cctxt#error
          "You must add --force to your command-line to execute this command. \
           As a reminder, patching the state is an advanced and unsafe \
           procedure.")

let export_snapshot
    ( data_dir,
      dest,
      no_checks,
      compress_on_the_fly,
      uncompressed,
      compact,
      rollup_node_endpoint,
      level ) filename (cctxt : Client_context.full) =
  let open Lwt_result_syntax in
  let*! compression =
    match (compress_on_the_fly, uncompressed) with
    | true, true ->
        cctxt#error "Cannot have both --uncompressed and --compress-on-the-fly"
    | true, false -> Lwt.return Snapshots.On_the_fly
    | false, false -> Lwt.return Snapshots.After
    | false, true -> Lwt.return Snapshots.No
  in
  let* snapshot_file =
    if compact then
      Snapshots.export_compact
        cctxt
        ~no_checks
        ~compression
        ~data_dir
        ~dest
        ~filename
        ~level
    else
      Snapshots.export
        ?rollup_node_endpoint
        cctxt
        ~no_checks
        ~compression
        ~data_dir
        ~dest
        ~filename
        ~level
  in
  let*! () = cctxt#message "Snapshot exported to %s@." snapshot_file in
  return_unit

let export_snapshot_auto_name =
  let open Tezos_clic in
  command
    ~group
    ~desc:"Export a snapshot of the rollup node state."
    (args8
       data_dir_arg
       Cli.snapshot_dir_arg
       Cli.no_checks_arg
       Cli.compress_on_the_fly_arg
       Cli.uncompressed
       Cli.compact
       Cli.rollup_node_endpoint_arg
       Cli.snapshot_level_arg)
    (prefixes ["snapshot"; "export"] @@ stop)
    (fun params cctxt -> export_snapshot params None cctxt)

let export_snapshot_named =
  let open Tezos_clic in
  command
    ~group
    ~desc:"Export a snapshot of the rollup node state to a given file."
    (args7
       data_dir_arg
       Cli.no_checks_arg
       Cli.compress_on_the_fly_arg
       Cli.uncompressed
       Cli.compact
       Cli.rollup_node_endpoint_arg
       Cli.snapshot_level_arg)
    (prefixes ["snapshot"; "export"] @@ Cli.snapshot_file_param @@ stop)
    (fun ( data_dir,
           no_checks,
           compress_on_the_fly,
           uncompressed,
           compact,
           rollup_node_endpoint,
           level )
         filename
         cctxt
       ->
      export_snapshot
        ( data_dir,
          None,
          no_checks,
          compress_on_the_fly,
          uncompressed,
          compact,
          rollup_node_endpoint,
          level )
        (Some filename)
        cctxt)

let import_snapshot =
  let open Tezos_clic in
  command
    ~group
    ~desc:"Import a snapshot file in a rollup node."
    (args6
       data_dir_arg
       Cli.no_checks_arg
       Cli.import_force_switch
       Cli.apply_unsafe_patches_switch
       Cli.import_level_arg
       Cli.dal_node_endpoint_arg)
    (prefixes ["snapshot"; "import"] @@ Cli.snapshot_file_or_url_param @@ stop)
    (fun ( data_dir,
           no_checks,
           force,
           apply_unsafe_patches,
           level,
           dal_node_endpoint )
         snapshot_file
         cctxt
       ->
      let open Lwt_result_syntax in
      let* () =
        Snapshots.import
          ~apply_unsafe_patches
          cctxt
          ~no_checks
          ~force
          ?dal_node_endpoint
          ?level
          ~data_dir
          ~snapshot_file
      in
      let*! () = cctxt#message "Snapshot successfully imported@." in
      return_unit)

let snapshot_info =
  let open Tezos_clic in
  command
    ~group
    ~desc:"Display information about a snapshot file."
    no_options
    (prefixes ["snapshot"; "info"] @@ Cli.snapshot_file_or_url_param @@ stop)
    (fun () snapshot_file cctxt ->
      let open Lwt_result_syntax in
      let* ( Snapshots.Header.
               {version = _; history_mode; address; head_level; last_commitment},
             compressed ) =
        Snapshots.info ~snapshot_file
      in
      let*! () =
        cctxt#message
          "@[<v 0>Valid smart rollup node snapshot.@,\
           Format:          %scompressed@,\
           History mode:    %s@,\
           Rollup address:  %a@,\
           Head level:      %ld@,\
           Last commitment: %a@]"
          (match compressed with `Compressed -> "" | `Uncompressed -> "un")
          (Configuration.string_of_history_mode history_mode)
          Address.pp
          address
          head_level
          Commitment.Hash.pp
          last_commitment
      in
      return_unit)

let openapi_command =
  let open Tezos_clic in
  let open Lwt_result_syntax in
  command
    ~group
    ~desc:"Generate OpenAPI specification."
    (args1 Cli.protocol_hash_arg)
    (prefixes ["generate"; "openapi"] @@ stop)
    (fun protocol cctxt ->
      let* openapi_json = Rpc_directory.generate_openapi ?protocol cctxt in
      let openapi_json_str =
        Data_encoding.Json.to_string ~minify:true openapi_json
      in
      let*! () = cctxt#message "%s" openapi_json_str in
      return_unit)

let list_metrics_command =
  let open Lwt_result_syntax in
  let open Tezos_clic in
  command
    ~group
    ~desc:"List the metrics exported by the smart rollup node."
    (args1 disable_performance_metrics_arg)
    (prefixes ["list"; "metrics"] @@ stop)
  @@ fun disable_performance_metrics ctxt ->
  let*! metrics = Metrics.listing ~disable_performance_metrics in
  let*! () = ctxt#message "%s" metrics in
  return_unit

let replay_block_command =
  let open Tezos_clic in
  command
    ~group
    ~desc:"Replay a given L1 block."
    (args2 data_dir_arg Cli.profiling_arg)
    (prefixes ["replay"; "block"] @@ Cli.block_hash_or_level_param @@ stop)
    (fun (data_dir, profiling) block cctxt ->
      Rollup_node_daemon.Replay.replay_block ?profiling ~data_dir cctxt block)

let replay_blocks_command =
  let open Tezos_clic in
  command
    ~group
    ~desc:"Replay a sequence of L1 blocks."
    (args2 data_dir_arg Cli.profiling_arg)
    (prefixes ["replay"; "blocks"; "from"]
    @@ Cli.level_param @@ prefix "to" @@ Cli.level_param @@ stop)
    (fun (data_dir, profiling) start_level end_level cctxt ->
      Rollup_node_daemon.Replay.replay_blocks
        ?profiling
        ~data_dir
        cctxt
        start_level
        end_level)

let sc_rollup_commands () =
  [
    config_init_command;
    run_command;
    legacy_run_command;
    sandbox_command;
    protocols_command;
    dump_metrics;
    dump_durable_storage;
    patch_durable_storage;
    export_snapshot_auto_name;
    export_snapshot_named;
    import_snapshot;
    snapshot_info;
    openapi_command;
    list_metrics_command;
    replay_block_command;
    replay_blocks_command;
  ]
  @ Repair.commands

let select_commands _ctxt _ = Lwt_result_syntax.return (sc_rollup_commands ())

let global_options () =
  let open Client_config in
  Tezos_clic.args11
    (base_dir_arg ())
    (no_base_dir_warnings_switch ())
    (timings_switch ())
    (log_requests_switch ())
    (better_errors ())
    (addr_arg ())
    (port_arg ())
    (tls_switch ())
    (endpoint_arg ())
    (remote_signer_arg ())
    (password_filename_arg ())

module Daemon_node_config = struct
  type t =
    string option
    * bool
    * bool
    * bool
    * bool
    * string option
    * int option
    * bool
    * Uri.t option
    * Uri.t option
    * string option

  let global_options = global_options

  let parse_config_args = Client_config.parse_config_args

  let default_chain = Client_config.default_chain

  let default_block = Client_config.default_block

  let default_base_dir = Client_config.default_base_dir

  let default_media_type = Daemon_config.default_media_type

  let other_registrations = Client_config.other_registrations

  let default_daily_logs_path = None

  let logger = None

  let clic_commands ~base_dir:_ ~config_commands:_ ~builtin_commands:_
      ~other_commands ~require_auth:_ =
    other_commands

  let advertise_log_levels = Some true

  let version =
    Some Tezos_version_value.Bin_version.octez_smart_rollup_node_version_string
end

let () = Tezos_layer2_store.Snapshot_utils.add_download_command ()

let () = Client_main_run.run (module Daemon_node_config) ~select_commands
