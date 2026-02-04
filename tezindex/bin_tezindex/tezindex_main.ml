(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

open Lwt_result_syntax

(* (\* Must exists somewhere but where ! *\) *)
(* let print_location f ((fl, fc), (tl, tc)) = *)
(*   if Int.equal fl tl then *)
(*     if Int.equal fc tc then Format.fprintf f "line %i character %i" fl fc *)
(*     else Format.fprintf f "line %i characters %i-%i" fl fc tc *)
(*   else Format.fprintf f "lines %i-%i characters %i-%i" fl tl fc tc *)

(* let _parse_conf file = *)
(*   (\* [non_dir_file] from [Cmdliner] already checks that the file exists. *\) *)
(*   let ic = open_in file in *)
(*   match Ezjsonm.from_channel_result ic with *)
(*   | Error err -> *)
(*       Format.eprintf *)
(*         "Error in %s: %a:@ %s@." *)
(*         file *)
(*         (Format.pp_print_option print_location) *)
(*         (Ezjsonm.read_error_location err) *)
(*         (Ezjsonm.read_error_description err) ; *)
(*       exit 1 *)
(*   | Ok json -> ( *)
(*       try Data_encoding.Json.destruct Config.encoding json *)
(*       with e -> *)
(*         let () = *)
(*           Format.eprintf *)
(*             "@[<v>@[Invalid configuration in %s:@ @[%a@]@]@ Configuration file \ *)
(*              format is@ @[%a@]@]@." *)
(*             file *)
(*             (Data_encoding.Json.print_error ?print_unknown:None) *)
(*             e *)
(*             Json_schema.pp *)
(*             (Data_encoding.Json.schema Config.encoding) *)
(*         in *)
(*         exit 1) *)

(* let run (conf : Config.t) = *)
(*   (\* let open Lwt.Syntax in *\) *)
(*   Lib_tezindex_base.Log.verbosity := conf.Config.verbosity ; *)
(*   let _logger = Lib_tezindex_base.Log.logger () in *)
(*   let _uri = Uri.of_string conf.Config.db_uri in *)
(*   0 *)

(* let () = *)
(*   let open Cmdliner in *)
(*   let version = Tezos_version_value.Bin_version.octez_version_string in *)
(*   let doc = "The tezindex indexer" in *)
(*   let config = *)
(*     let doc = "The configuration file" in *)
(*     Arg.( *)
(*       required & pos 0 (some non_dir_file) None & info [] ~docv:"CONFIG" ~doc) *)
(*   in *)
(*   let action config = run (parse_conf config) in *)
(*   let info = Cmd.info Sys.executable_name ~version ~doc in *)
(*   let term = Term.(const action $ config) in *)
(*   exit @@ Cmd.eval' @@ Cmd.v info term *)

let group = {Tezos_clic.name = "tezindex"; Tezos_clic.title = "A Tezos indexer"}

let select_commands _ctxt Config.{chain = _; _} =
  return
    [
      Tezos_clic.command
        ~group
        ~desc:"run the Octez indexer"
        Tezos_clic.no_options
        (Tezos_clic.fixed ["run"])
        (fun _ _cctxt ->
          let _logger = Log.logger () in
          return_unit);
    ]

let () = Client_main_run.run (module Config) ~select_commands
