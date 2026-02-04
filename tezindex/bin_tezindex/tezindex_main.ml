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

let run cctxt =
  let logger = Log.logger () in
  let* () = Client_confirmations.wait_for_bootstrapped cctxt in
  let () = Log.info logger (fun () -> "Node bootstrapped") in
  let main =
    let*! () =
      Lwt.join [General_archiver.Server_loops.balance_update_loop cctxt]
    in
    let () = Server_archiver.stop () in
    Lwt.return_unit
  in
  let*! out = Lwt.join [main] in
  return out

(* let _ = General_archiver.Server_loops.blocks_loop in *)
(* let*! head_stream = Shell_services.Monitor.heads cctxt cctxt#chain in *)
(* Log.warning logger (fun () -> "Head stream started") ; *)
(* let*! _ = *)
(*   match head_stream with *)
(*   | Error e -> *)
(*       Log.fatal logger (fun () -> "Head stream error") ; *)
(*       print_error logger e *)
(*   | Ok (head_stream, _stopper) -> *)
(*       Lwt_stream.iter_s *)
(*         (fun (_hash, header) -> *)
(*           Log.info logger (fun () -> *)
(*               Format.sprintf "Level %ld" header.Block_header.shell.level) ; *)
(*           let*! metadata = *)
(*             PtTALLiN_machine.Block_services.metadata cctxt () *)
(*             (\* Shell_services.Blocks.metadata ~block:(`Hash (hash, 0)) cctxt () *\) *)
(*             (\* Shell_services.Blocks.header *\) *)
(*             (\*   ~chain:cctxt#chain *\) *)
(*             (\*   ~block:(`Head 0) *\) *)
(*             (\*   cctxt *\) *)
(*             (\*   () *\) *)
(*           in *)
(*           match metadata with *)
(*           | Error e -> *)
(*               Log.fatal logger (fun () -> "Metadata error") ; *)
(*               print_error logger e *)
(*           | Ok _metadata -> Lwt.return_unit) *)
(*         head_stream *)
(* in *)
(* return_unit *)

let select_commands _ctxt Config.{chain = _; _} =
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
          run cctxt);
    ]

(* module M001 = PtCJ7pwo_machine.M *)
(* module M002 = PsYLVpVv_machine.M *)
(* module M003 = PsddFKi3_machine.M *)
(* module M004 = Pt24m4xi_machine.M *)
(* module M005 = PsBabyM1_machine.M *)
(* module M006 = PsCARTHA_machine.M *)
(* module M007 = PsDELPH1_machine.M *)
(* module M008 = PtEdo2Zk_machine.M *)
(* module M009 = PsFLoren_machine.M *)
(* module M010 = PtGRANAD_machine.M *)
(* module M011 = PtHangz2_machine.M *)
(* module M012 = Psithaca_machine.M *)
(* module M013 = PtJakart_machine.M *)
(* module M014 = PtKathma_machine.M *)
(* module M015 = PtLimaPt_machine.M *)
(* module M016 = PtMumbai_machine.M *)
(* module M017 = PtNairob_machine.M *)
(* module M018 = Proxford_machine.M *)
(* module M019 = PtParisB_machine.M *)
(* module M020 = PsParisC_machine.M *)
(* module M021 = PsQuebec_machine.M *)
(* module M022 = PsRiotum_machine.M *)
(* module M023 = PtSeouLo_machine.M *)
module M024 = PtTALLiN_machine.M
(* module Malpha = Alpha_machine.M *)

let () = Client_main_run.run (module Config) ~select_commands
