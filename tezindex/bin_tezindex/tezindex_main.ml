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

let init_pool logger (config : Config.config) =
  let open Lwt_result_syntax in
  let ext = Filename.extension config.db_name in
  let uri =
    match ext with
    | ".sqlite" ->
        Uri.of_string
          ("sqlite3:" ^ Filename.concat config.basedir config.db_name)
    | s ->
        let () =
          Log.info logger (fun () ->
              Format.sprintf "Extension %s not supported" s)
        in
        assert false
  in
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

let run cctxt config =
  let logger = Log.logger () in
  let*! pool = init_pool logger config in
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

let pp_config logger (config : Config.config) =
  let pp_watched_addresses fmt addresses =
    Signature.Public_key_hash.Set.iter
      (fun address ->
        Format.fprintf fmt "%a," Signature.Public_key_hash.pp_short address)
      addresses
  in
  Log.info logger (fun () ->
      Format.asprintf
        "Config:@.  base-dir: %s@.  db-name: %s@.  watched addresses: %a"
        config.basedir
        config.db_name
        pp_watched_addresses
        config.watched_addresses)

let select_commands _http_ctxt (_config : Client_config.cli_args) =
  let group =
    {Tezos_clic.name = "tezindex"; Tezos_clic.title = "A Tezos indexer"}
  in
  return
    [
      Tezos_clic.command
        ~group
        ~desc:"run the Octez indexer"
        Tezos_clic.(
          args4
            (Config.rpc_listen_addr_arg ())
            (Config.external_rpc_listen_addr_arg ())
            (Config.db_name_arg ())
            (Config.watched_address_arg ()))
        (Tezos_clic.fixed ["run"])
        (fun ( rpc_listen_addr,
               external_rpc_listen_addr,
               db_name,
               watched_addresses )
             cctxt
           ->
          Log.verbosity := DEBUG ;
          let logger = Log.logger () in
          List.iter
            (fun h -> Log.info logger (fun () -> Protocol_hash.to_b58check h))
            !General_archiver.supported_protocols ;

          let config =
            Config.get_config
              cctxt#get_base_dir
              rpc_listen_addr
              external_rpc_listen_addr
              db_name
              watched_addresses
          in
          pp_config logger config ;
          run cctxt config);
    ]

module M024 = PtTALLiN_machine.M
(* module Malpha = Alpha_machine.M *)

let () = Client_main_run.run (module Config) ~select_commands
