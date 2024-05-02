open Tezos_grpc_echo_example_client
open Tezos_clic

let streamed_response_switch =
  switch
    ~doc:"Enables streamed response"
    ~short:'S'
    ~long:"streamed-response"
    ()

let rpc_address_arg =
  let default = "127.0.0.1" in
  default_arg
    ~long:"rpc-addr"
    ~placeholder:"rpc-address|ip"
    ~doc:
      (Format.sprintf
         "The address the echo server listens to. Default value is %s."
         default)
    ~default
    (Client_config.string_parameter ())

let positive_int_parameter =
  Tezos_clic.parameter (fun _cctxt p ->
      let open Lwt_result_syntax in
      let* i =
        try Lwt.return_ok (int_of_string p)
        with _ -> failwith "Invalid port parameter, use a positive integer"
      in
      if i < 0 then failwith "Invalid port parameter, use a positive integer"
      else return i)

let rpc_port_arg =
  let default = 50051 |> string_of_int in
  default_arg
    ~long:"rpc-port"
    ~placeholder:"rpc-port"
    ~doc:
      (Format.sprintf
         "The port the echo server listens to. Default value is %s."
         default)
    ~default
    positive_int_parameter

let commands =
  [
    command
      ~group:
        {
          name = "echo";
          title = "Command for sending echo requests to the server";
        }
      ~desc:"Grpc echo client"
      (args3 streamed_response_switch rpc_address_arg rpc_port_arg)
      (prefix "echo" @@ seq_of_param
      @@ string ~name:"words" ~desc:"Words that will be echoed")
      (fun (should_use_streamed_rpc, rpc_address, rpc_port) words _cctxt ->
        let open Lwt_result_syntax in
        let* client = Client.make rpc_address rpc_port in
        let*! () = Lwt_io.printf "Successfully connected to server\n" in
        let words = String.concat " " words in
        if should_use_streamed_rpc then
          let* stream = Client.server_streaming_echo_call client words in
          let rec loop () =
            let*! next_item = Lwt_stream.get stream in
            match next_item with
            | Some item ->
                let*! () =
                  match item with
                  | Ok word -> Lwt_io.printf "Received back item: %s\n" word
                  | Error _ -> Lwt_io.printf " Error while receiving item\n"
                in
                loop ()
            | None -> return ()
          in
          loop ()
        else
          let* response = Client.single_echo_call ~timeout:10 client words in
          let*! () =
            match response with
            | Some response ->
                Lwt_io.printf "Received response back: %s\n" response
            | None ->
                Lwt_io.printf
                  "Request was successful but Received empty response\n"
          in
          return ());
  ]

module Custom_client_config : Client_main_run.M = struct
  type t = unit

  let default_base_dir = "/tmp"

  let global_options () = args1 @@ constant ()

  let parse_config_args ctx argv =
    let open Lwt_result_syntax in
    let* (), remaining =
      Tezos_clic.parse_global_options (global_options ()) ctx argv
    in
    let open Client_config in
    return (default_parsed_config_args, remaining)

  let default_chain = `Main

  let default_block = `Head 0

  let default_daily_logs_path = None

  let default_media_type = Tezos_rpc_http.Media_type.Command_line.Binary

  let other_registrations = None

  let clic_commands ~base_dir:_ ~config_commands:_ ~builtin_commands:_
      ~other_commands:_ ~require_auth:_ =
    commands

  let logger = None
end

let () =
  let open Lwt_result_syntax in
  let select_commands _ctx _ = return commands in
  Client_main_run.run (module Custom_client_config) ~select_commands
