(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

module Parameter = struct
  let endpoint =
    Tezos_clic.parameter (fun _ uri -> Lwt.return_ok (Uri.of_string uri))

  let header =
    Tezos_clic.parameter (fun _ header ->
        Lwt.return
        @@
        match String.split_on_char '=' header with
        | [h; v] -> Ok (String.trim h, String.trim v)
        | _ ->
            error_with
              "%s does not satisfy the expected header=value syntax"
              header)

  let int =
    Tezos_clic.parameter (fun _ n ->
        Option.to_result
          ~none:[error_of_fmt "Expected an integer, got %s" n]
          (int_of_string_opt n)
        |> Lwt.return)

  let string = Tezos_clic.parameter (fun _ s -> Lwt.return_ok s)

  let float =
    Tezos_clic.parameter (fun _ n ->
        Option.to_result
          ~none:[error_of_fmt "Expected a float, got %s" n]
          (float_of_string_opt n)
        |> Lwt.return)

  let tez =
    Tezos_clic.parameter (fun _ n ->
        let open Lwt_result_syntax in
        Lwt.catch
          (fun () ->
            match String.split_on_char '.' n with
            | [n] -> return Z.(of_int (int_of_string n) * pow (of_int 10) 18)
            | [n; m] ->
                let int_of_string = function
                  | "" -> 0
                  | other -> int_of_string other
                in
                let n = Z.(of_int (int_of_string n) * pow (of_int 10) 18) in
                let m =
                  Z.(
                    of_int (int_of_string m)
                    * pow (of_int 10) Stdlib.(18 - String.length m))
                in
                return (Z.add n m)
            | _ -> assert false)
          (fun _ -> failwith "%s is not a valid balance" n))

  let scenario =
    Tezos_clic.parameter (fun _ token ->
        let open Lwt_result_syntax in
        match String.uppercase_ascii token with
        | "XTZ" -> return `XTZ
        | "ERC20" -> return `ERC20
        | _ -> failwith "Expected <xtz | erc20>, got %s" token)

  let family =
    Tezos_clic.parameter (fun _ token ->
        let open Lwt_result_syntax in
        let family =
          Evm_node_lib_dev_encoding.L2_types.Chain_family.of_string_exn token
        in
        return family)
end

module Arg = struct
  let verbose =
    Tezos_clic.switch
      ~short:'v'
      ~long:"verbose"
      ~doc:"Sets logging level to debug"
      ()

  let endpoint ~default ~long ~doc =
    Tezos_clic.default_arg
      ~default
      ~long
      ~doc
      ~placeholder:"URL"
      Parameter.endpoint

  let relay_endpoint =
    endpoint
      ~default:"https://relay.ghostnet.etherlink.com"
      ~long:"relay-endpoint"
      ~doc:"Endpoint used to inject transactions and receive early confirmation"

  let rpc_endpoint =
    endpoint
      ~default:"https://node.ghostnet.etherlink.com"
      ~long:"rpc-endpoint"
      ~doc:"Endpoint used to fetch the state of the chain"

  let ws_endpoint =
    Tezos_clic.arg
      ~placeholder:"URL"
      ~long:"ws-endpoint"
      ~doc:
        "Enable websocket new heads subscription instead of the blueprint \
         follower using the provided endpoint."
      Parameter.endpoint

  let max_active_eoa =
    let default = "1" in
    Tezos_clic.default_arg
      ~default
      ~long:"max-active-eoa"
      ~short:'m'
      ~placeholder:"N"
      ~doc:
        "Maximum number of Externally Owned Accounts (EOA) actively sending \
         transaction during an experiment"
      Parameter.int

  let max_transaction_batch_length =
    Tezos_clic.arg
      ~long:"max-transaction-batch-length"
      ~short:'b'
      ~placeholder:"N"
      ~doc:
        "Maximum number of transactions injected at each tick; if this option \
         is not given there is no limit"
      Parameter.int

  let max_lifespan_s =
    let default = "2" in
    Tezos_clic.default_arg
      ~default
      ~long:"max-lifespan"
      ~placeholder:"N"
      ~doc:
        "Maximum lifespan of transactions before considered dropped, in second"
      Parameter.int

  let spawn_interval =
    let default = "0.5" in
    Tezos_clic.default_arg
      ~default
      ~long:"spawn-interval"
      ~short:'s'
      ~placeholder:"SECONDS"
      ~doc:"Minimum time span between the activation of two EOA"
      Parameter.float

  let tick_interval =
    let default = "0.25" in
    Tezos_clic.default_arg
      ~default
      ~long:"tick-interval"
      ~short:'t'
      ~placeholder:"SECONDS"
      ~doc:
        "The time span between two ticks of the Tx queue, responsible for \
         injecting transactions to the relay endpoint"
      Parameter.float

  let base_fee_factor =
    let default = "1.0" in
    Tezos_clic.default_arg
      ~default
      ~long:"base-fee-factor"
      ~short:'f'
      ~placeholder:"FACTOR"
      ~doc:
        "The factor applied to the base fee per gas returned by the \
         `eth_estimateGas` RPC. A factor higher than 1 increases the \
         under-approximation of the balance for each account. A factor lower \
         than 1 will mostly likely to produce invalid transactions."
      Parameter.float

  let initial_balance =
    let default = "1.0" in
    Tezos_clic.default_arg
      ~default
      ~long:"initial-balance"
      ~short:'i'
      ~placeholder:"BALANCE"
      ~doc:
        "The amount of funds to transfer to EOAs for spamming the targeted \
         network (expressed in the primary unit of the targeted EVM-compatible \
         chain, e.g., tez for Etherlink, Eth for Ethereum, etc.)"
      Parameter.tez

  let controller =
    Tezos_clic.arg
      ~long:"controller"
      ~short:'c'
      ~placeholder:"SIGNER"
      ~doc:
        "Controller key. For EVM family: 0x... hex secret key (or GCP key \
         string). For Michelson family: Tezos secret key (edsk...)."
      Parameter.string

  let scenario =
    let default = "xtz" in
    Tezos_clic.default_arg
      ~default
      ~long:"scenario"
      ~placeholder:"xtz | erc20"
      ~doc:
        "Specifies the transfer mode: ERC20 transfers or native XTZ transfers."
      Parameter.scenario

  let chain_family =
    let default = "evm" in
    Tezos_clic.default_arg
      ~default
      ~long:"family"
      ~placeholder:"evm | michelson"
      ~doc:"Specifies the chain family: EVM or Michelson."
      Parameter.family

  let elapsed_time_between_report =
    let default = "60." in
    Tezos_clic.default_arg
      ~default
      ~long:"report"
      ~short:'r'
      ~placeholder:"SECONDS"
      ~doc:"The elapsed time between two reports of measured TPS."
      Parameter.float

  let txs_salvo_eoa =
    let default = "1" in
    Tezos_clic.default_arg
      ~default
      ~long:"txs-per-salvo"
      ~placeholder:""
      ~doc:
        "The number of transactions an EOA inject before waiting for their \
         confirmation."
      Parameter.int

  let dummy_data_size =
    Tezos_clic.arg
      ~long:"dummy-data-size"
      ~placeholder:"BYTES"
      ~doc:
        "Size in bytes of dummy data to include in native XTZ transaction \
         payloads. This allows testing network capacity under load conditions \
         with data-heavy transactions. Only applicable with the `xtz` \
         scenario. If not set, no dummy data will be included in the \
         transactions."
      Parameter.int

  let retry_attempt =
    let default = "never" in
    Tezos_clic.default_arg
      ~default
      ~long:"retry-attempt"
      ~short:'a'
      ~placeholder:"never|always|INT"
      ~doc:
        "The number of time a transaction is retried when it has been dropped."
      (Tezos_clic.parameter
         Floodgate.(
           fun _ s ->
             let open Lwt_result_syntax in
             match s with
             | "always" -> return Always
             | "never" -> return Never
             | s ->
                 let*? n =
                   Option.to_result
                     ~none:
                       [
                         error_of_fmt
                           "Expected an integer, \"always\" or \"never\", got \
                            %s"
                           s;
                       ]
                     (int_of_string_opt s)
                 in
                 return (Number n)))

  let benchmark_instant_confirmations =
    Tezos_clic.arg
      ~placeholder:"CSV"
      ~long:"benchmark-instant-confirmations"
      ~doc:"Benchmark instant confirmations"
      Parameter.string

  let otlp_endpoint =
    Tezos_clic.arg
      ~doc:
        "A base endpoint URL for any signal type, with an optionally-specified \
         port number."
      ~placeholder:"endpoint"
      ~env:"OTEL_EXPORTER_OTLP_ENDPOINT"
      ~long:"otlp-endpoint"
      Parameter.endpoint

  let otlp_traces_endpoint =
    Tezos_clic.arg
      ~doc:
        "Endpoint URL for trace data only, with an optionally-specified port \
         number.\n\
         Typically ends with v1/traces when using OTLP/HTTP."
      ~placeholder:"endpoint"
      ~env:"OTEL_EXPORTER_OTLP_TRACES_ENDPOINT"
      ~long:"otlp-traces-endpoint"
      Parameter.endpoint

  let otlp_logs_endpoint =
    Tezos_clic.arg
      ~doc:
        "Endpoint URL for log data only, with an optionally-specified port \
         number.\n\
         Typically ends with v1/logs when using OTLP/HTTP."
      ~placeholder:"endpoint"
      ~env:"OTEL_EXPORTER_OTLP_LOGS_ENDPOINT"
      ~long:"otlp-logs-endpoint"
      Parameter.endpoint

  let otlp_headers =
    Tezos_clic.multiple_arg
      ~doc:"Header to apply to all outgoing data (traces, metrics, and logs)."
      ~placeholder:"header=value"
      ~env:"OTEL_EXPORTER_OTLP_HEADERS"
      ~long:"otlp-header"
      Parameter.header

  let otlp_environment =
    Tezos_clic.arg
      ~doc:"DD_ENV"
      ~placeholder:"env"
      ~long:"otlp-env"
      Parameter.string
end

let otlp_args =
  Tezos_clic.args5
    Arg.otlp_endpoint
    Arg.otlp_traces_endpoint
    Arg.otlp_logs_endpoint
    Arg.otlp_headers
    Arg.otlp_environment

let controller_of_string : type f.
    f Evm_node_lib_dev_encoding.L2_types.chain_family ->
    string ->
    f Account.signer tzresult Lwt.t =
 fun chain_family str ->
  let open Lwt_result_syntax in
  match chain_family with
  | Evm_node_lib_dev_encoding.L2_types.EVM -> (
      match Configuration.gcp_key_from_string_opt str with
      | None ->
          let*? secret_key = Eth_signer.secret_key_from_hex (`Hex str) in
          return (Account.Eth_signer (Eth_signer.from_secret_key secret_key))
      | Some key ->
          let* eth =
            Eth_signer.from_gcp_key
              {
                pool_size = 2;
                authentication_method = Gcloud_auth;
                authentication_retries = 2;
                authentication_frequency_min = 30;
                authentication_retry_backoff_sec = 5;
                authentication_timeout_sec = 5;
                gcloud_path = "gcloud";
              }
              key
          in
          return (Account.Eth_signer eth))
  | Evm_node_lib_dev_encoding.L2_types.Michelson ->
      let*? sk =
        Signature.V2.Secret_key.of_b58check_opt str
        |> Option.to_result
             ~none:
               [
                 error_of_fmt
                   "Invalid Tezos secret key (expected edsk...), got %s"
                   str;
               ]
      in
      return (Account.Mich_signer sk)

let log_config ~verbose () =
  let open Tezos_base_unix.Internal_event_unix in
  Debug.set_enabled verbose ;
  let config =
    make_with_defaults ~verbosity:(if verbose then Info else Notice) ()
  in
  init ~config ()

let require ~error_msg arg =
  let open Lwt_result_syntax in
  match arg with Some arg -> return arg | None -> failwith "%s" error_msg

let with_traces_url endpoint (c : Octez_telemetry.Opentelemetry_config.t) =
  match endpoint with
  | Some endpoint ->
      {
        c with
        enable = true;
        config =
          Opentelemetry_client_cohttp_lwt.Config.make
            ~url_traces:(Uri.to_string endpoint)
            ~url_logs:c.config.url_logs
            ~headers:c.config.headers
            ();
      }
  | None -> c

let with_logs_url endpoint (c : Octez_telemetry.Opentelemetry_config.t) =
  match endpoint with
  | Some endpoint ->
      {
        c with
        enable = true;
        config =
          Opentelemetry_client_cohttp_lwt.Config.make
            ~url_logs:(Uri.to_string endpoint)
            ~url_traces:c.config.url_traces
            ~headers:c.config.headers
            ();
      }
  | None -> c

let with_url endpoint c =
  match endpoint with
  | Some endpoint ->
      c
      |> with_logs_url (Some (Uri.with_path endpoint "/v1/logs"))
      |> with_traces_url (Some (Uri.with_path endpoint "/v1/traces"))
  | None -> c

let with_headers headers (c : Octez_telemetry.Opentelemetry_config.t) =
  match headers with
  | Some headers ->
      {
        c with
        enable = true;
        config =
          Opentelemetry_client_cohttp_lwt.Config.make
            ~url_logs:c.config.url_logs
            ~url_traces:c.config.url_traces
            ~headers
            ();
      }
  | None -> c

let with_env env (c : Octez_telemetry.Opentelemetry_config.t) =
  match env with Some env -> {c with environment = Some env} | None -> c

let with_otlp ~data_dir (otlp_url, otlp_traces, otlp_logs, otlp_headers, env) =
  let config =
    Octez_telemetry.Opentelemetry_config.default |> with_url otlp_url
    |> with_logs_url otlp_logs
    |> with_traces_url otlp_traces
    |> with_headers otlp_headers |> with_env env
  in
  Octez_telemetry.Opentelemetry_setup.setup
    ~data_dir
    ~service_namespace:"floodgate"
    ~service_name:"floodgate"
    ~version:
      (Format.sprintf
         "floodgate-%s"
         Tezos_version_value.Current_git_info.abbreviated_commit_hash)
    config

let run_command =
  let open Tezos_clic in
  command
    ~desc:"Start Floodgate to spam an EVM or Michelson network"
    Arg.(
      merge_options
        (args19
           verbose
           chain_family
           relay_endpoint
           rpc_endpoint
           ws_endpoint
           controller
           max_active_eoa
           max_transaction_batch_length
           max_lifespan_s
           spawn_interval
           tick_interval
           base_fee_factor
           initial_balance
           scenario
           txs_salvo_eoa
           elapsed_time_between_report
           dummy_data_size
           retry_attempt
           benchmark_instant_confirmations)
        otlp_args)
    (prefixes ["run"] @@ stop)
    (fun ( ( verbose,
             chain_family,
             relay_endpoint,
             rpc_endpoint,
             ws_endpoint,
             controller,
             max_active_eoa,
             max_transaction_batch_length,
             max_lifespan_s,
             spawn_interval,
             tick_interval,
             base_fee_factor,
             initial_balance,
             scenario,
             txs_per_salvo,
             elapsed_time_between_report,
             dummy_data_size,
             retry_attempt,
             benchmark_instant_confirmations ),
           otlp_args )
         ()
       ->
      let open Lwt_result_syntax in
      let*! () = log_config ~verbose () in
      let* controller =
        require ~error_msg:"Missing argument --controller" controller
      in
      let (Ex_chain_family chain_family) = chain_family in
      Debug.log
        "main: starting run chain_family=%s scenario=%s relay=%s rpc=%s ws=%s"
        (match chain_family with
        | Evm_node_lib_dev_encoding.L2_types.EVM -> "evm"
        | Evm_node_lib_dev_encoding.L2_types.Michelson -> "michelson")
        (match scenario with `XTZ -> "xtz" | `ERC20 -> "erc20")
        (Uri.to_string relay_endpoint)
        (Uri.to_string rpc_endpoint)
        (match ws_endpoint with
        | None -> "none"
        | Some uri -> Uri.to_string uri) ;
      let* controller = controller_of_string chain_family controller in
      let* () =
        if Option.is_some dummy_data_size && scenario <> `XTZ then
          failwith
            "the --dummy-data-size argument is only applicable with the `xtz` \
             scenario."
        else return_unit
      in
      Lwt_utils_unix.with_tempdir "floodgate_dir" @@ fun data_dir ->
      let* finalizer = with_otlp ~data_dir otlp_args in
      let _callback =
        Lwt_exit.register_clean_up_callback ~loc:__LOC__ (fun _ ->
            Lwt_utils_unix.safe_cancel_on_exit finalizer)
      in
      Floodgate.run
        ~chain_family
        ~relay_endpoint
        ~rpc_endpoint
        ~ws_endpoint
        ~controller
        ~max_active_eoa
        ~max_transaction_batch_length
        ~max_lifespan_s
        ~spawn_interval
        ~tick_interval
        ~base_fee_factor
        ~initial_balance
        ~txs_per_salvo
        ~elapsed_time_between_report
        ~scenario
        ~dummy_data_size
        ~retry_attempt
        ~benchmark_instant_confirmations)

let commands = [run_command]

let executable_name = Filename.basename Sys.executable_name

let global_options = Tezos_clic.no_options

let dispatch args =
  let open Lwt_result_syntax in
  let commands =
    Tezos_clic.add_manual
      ~executable_name
      ~global_options
      (if Unix.isatty Unix.stdout then Tezos_clic.Ansi else Tezos_clic.Plain)
      Format.std_formatter
      commands
  in
  let* (), remaining_args =
    Tezos_clic.parse_global_options global_options () args
  in
  Tezos_clic.dispatch commands () remaining_args

let handle_error = function
  | Ok _ -> ()
  | Error [Tezos_clic.Version] ->
      Format.printf "floodgate.0.0~dev\n" ;
      exit 0
  | Error [Tezos_clic.Help command] ->
      Tezos_clic.usage
        Format.std_formatter
        ~executable_name
        ~global_options
        (match command with None -> [] | Some c -> [c]) ;
      Stdlib.exit 0
  | Error errs ->
      Tezos_clic.pp_cli_errors
        Format.err_formatter
        ~executable_name
        ~global_options
        ~default:Error_monad.pp
        errs ;
      Stdlib.exit 1

let argv () = Array.to_list Sys.argv |> List.tl |> Stdlib.Option.get

let () =
  Random.self_init () ;
  ignore
    Tezos_clic.(
      setup_formatter
        ~isatty:(Unix.isatty Unix.stdout)
        Format.std_formatter
        Short) ;
  Lwt.Exception_filter.(set handle_all_except_runtime) ;
  Tezos_base_unix.Event_loop.main_run
    ~process_name:"etherlink floodgate"
    (fun () -> Lwt_exit.wrap_and_exit (dispatch (argv ())))
  |> handle_error
