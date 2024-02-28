(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2024 Functori, <contact@functori.com>                       *)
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

module Make (I : Injector_sigs.S) = struct
  module External_injection = External_injection.Make (I)

  module Processing = struct
    type state = I.worker

    let initial_state
        External_injection.
          {
            base_dir;
            endpoint;
            data_dir;
            retention_period;
            allowed_attempts;
            injection_ttl;
            signers;
            strategy;
            tags;
            state;
            _;
          } =
      let rpc_config =
        Tezos_rpc_http_client_unix.RPC_client_unix.
          {
            default_config with
            media_type = Daemon_config.default_media_type;
            endpoint;
          }
      in
      let cctxt =
        new Client_context_unix.unix_full
          ~base_dir
          ~chain:Daemon_config.default_chain
          ~block:Daemon_config.default_block
          ~confirmations:None
          ~password_filename:None (* TODO *)
          ~rpc_config
          ~verbose_rpc_error_diagnostics:false
      in
      Client_main_run.register_default_signer
        (cctxt :> Client_context.io_wallet) ;
      I.Single.init
        cctxt
        ~data_dir
        ?retention_period
        ?allowed_attempts
        ?injection_ttl
        state
        ~signers
        ~strategy
        ~tags

    let handle_request :
        type a.
        External_injection.parameters ->
        I.worker ->
        a External_injection.request ->
        [`Continue of a tzresult * I.worker | `Stop] Lwt.t =
     fun _parameters worker ->
      let open Lwt_syntax in
      let continue res = return (`Continue (res, worker)) in
      function
      | Add_operation o ->
          let* add_res = I.Single.add_pending_operation worker o in
          continue add_res
      | Inject ->
          let* () = I.Single.inject worker in
          continue (Ok ())
      | Operation_status h ->
          let res = I.Single.operation_status worker h in
          continue (Ok res)
      | Shutdown ->
          let* () = Lwt_io.flush_all () in
          let* () = I.Single.shutdown worker in
          return `Stop
      | Reconfigure_event_logging config ->
          let* res =
            Tezos_base_unix.Internal_event_unix.Configuration.reapply config
          in
          continue res
  end

  include
    Tezos_base_unix.External_process_main.Make (External_injection) (Processing)

  module Command_line = struct
    let parse_args () =
      let socket_dir = ref None in
      let args =
        Arg.
          [
            ( "--socket-dir",
              String
                (fun s ->
                  if not (Sys.file_exists s && Sys.is_directory s) then
                    raise
                      (Arg.Bad
                         (Format.sprintf "File '%s' is not a valid directory" s))
                  else socket_dir := Some s),
              {|<dir>
      When provided, the injector will communicate through a socket located
      at '<dir>/octez-injector-socket-<pid>' where <pid> is the
      octez-injector's process identifier. By default, the injector will
      communicate through its standard input and output.|}
            );
            ( "--version",
              Unit
                (fun () ->
                  Format.printf
                    "%s\n"
                    Tezos_version_value.Bin_version.octez_version_string ;
                  Stdlib.exit 0),
              " Display version information" );
          ]
      in
      let usage_msg =
        Format.sprintf "%s [--version] [--socket-dir <dir>]" Sys.argv.(0)
      in
      Arg.parse
        args
        (fun s -> raise (Arg.Bad (Format.sprintf "Unexpected argument: %s" s)))
        usage_msg ;
      !socket_dir

    let run () =
      let socket_dir = parse_args () in
      let main_promise = main ?socket_dir () in
      Stdlib.exit
        (let open Lwt_syntax in
        Lwt.Exception_filter.(set handle_all_except_runtime) ;
        Lwt_main.run
          (let* r = Lwt_exit.wrap_and_exit main_promise in
           match r with
           | Ok () -> Lwt_exit.exit_and_wait 0
           | Error err ->
               Format.eprintf "%a\n%!" pp_print_trace err ;
               Lwt_exit.exit_and_wait 1))
  end
end
