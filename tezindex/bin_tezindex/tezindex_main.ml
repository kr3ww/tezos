(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

open Lwt_result_syntax

let _print_error logger e =
  let () =
    Log.error logger (fun () ->
        Format.asprintf "%a@." Error_monad.pp_print_trace e)
  in
  Lwt.return_unit

let maybe_create_tables db_pool =
  Caqti_lwt_unix.Pool.use
    (fun (module Db : Caqti_lwt.CONNECTION) ->
      Tezos_lwt_result_stdlib.Lwtreslib.Bare.List.iter_es
        (fun req ->
          Db.exec (Caqti_request.Infix.(Caqti_type.(unit ->. unit)) req) ())
        Sql_requests.create_tables)
    db_pool

let init_pool _ =
  let open Lwt_result_syntax in
  (* let uri = Uri.of_string conf.Config.db_uri in *)
  let uri = Uri.of_string "sqlite3:db.sqlite" in
  let res = Caqti_lwt_unix.connect_pool ~env:Sql_requests.env uri in
  let show_error_and_exit e =
    let*! () = Lwt_io.eprintl (Caqti_error.show e) in
    assert false
  in
  match res with
  | Error e -> show_error_and_exit e
  | Ok pool ->
      let* () = maybe_create_tables pool in
      return pool

let _init_rpc_server cctxt config = Rpc_server.init cctxt config

let _get_config _config = assert false

let run cctxt _config =
  let logger = Log.logger () in
  let*! pool = init_pool () in
  let pool = match pool with Error _ -> assert false | Ok pool -> pool in
  let* () = Client_confirmations.wait_for_bootstrapped cctxt in
  let () = Log.info logger (fun () -> "Node bootstrapped") in
  let main =
    let*! () =
      Lwt.join [General_archiver.Server_loops.balance_update_loop cctxt pool]
    in
    let () = Server_archiver.stop () in
    Lwt.return_unit
  in
  (* let config = get_config config in *)
  (* let* _rpc_server = init_rpc_server config cctxt in *)
  let*! out = Lwt.join [main] in
  return out

let select_commands _http_ctxt (config : Config.cli_args) =
  let group =
    {Tezos_clic.name = "tezindex"; Tezos_clic.title = "A Tezos indexer"}
  in
  return
    [
      Tezos_clic.command
        ~group
        ~desc:"run the Octez indexer"
        Tezos_clic.no_options
        (Tezos_clic.fixed ["run"])
        (fun () cctxt ->
          Log.verbosity := DEBUG ;
          let logger = Log.logger () in
          List.iter
            (fun h -> Log.info logger (fun () -> Protocol_hash.to_b58check h))
            !General_archiver.supported_protocols ;
          (* let () = *)
          (*   Log.info logger (fun () -> *)
          (*       Format.asprintf "BASE DIR %s" cctxt#get_base_dir) *)
          (* in *)
          run cctxt config);
    ]

module M024 = PtTALLiN_machine.M
(* module Malpha = Alpha_machine.M *)

let () = Client_main_run.run (module Config) ~select_commands
