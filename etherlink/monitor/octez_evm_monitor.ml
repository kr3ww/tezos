(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(* Copyright (c) 2023 Functori <contact@functori.com>                        *)
(* Copyright (c) 2023 Marigold <contact@marigold.dev>                        *)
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

open Tezos_base.TzPervasives

type head = {level : Z.t; timestamp : Tezos_base.Time.Protocol.t}

type monitor = {rollup : head; sequencer : head}

let monitor_encoding =
  let open Data_encoding in
  conv
    (fun {rollup; sequencer} ->
      (rollup.level, rollup.timestamp, sequencer.level, sequencer.timestamp))
    (fun (rollup_level, rollup_timestamp, sequencer_level, sequencer_timestamp) ->
      {
        rollup = {level = rollup_level; timestamp = rollup_timestamp};
        sequencer = {level = sequencer_level; timestamp = sequencer_timestamp};
      })
    (obj4
       (req "rollup_level" z)
       (req "rollup_timestamp" Tezos_base.Time.Protocol.encoding)
       (req "sequencer_level" z)
       (req "sequencer_timestamp" Tezos_base.Time.Protocol.encoding))

let dummy_head () =
  {level = Z.of_int 1000; timestamp = Evm_node_lib_dev.Helpers.now ()}

let dummy_monitor () = {rollup = dummy_head (); sequencer = dummy_head ()}

let monitor_to_string monitor =
  Data_encoding.Json.construct monitor_encoding monitor
  |> Data_encoding.Json.to_string

let endpoint =
  Tezos_clic.parameter (fun _ uri -> Lwt.return_ok (Uri.of_string uri))

let run_monitor =
  let open Tezos_clic in
  let open Lwt_result_syntax in
  command
    ~desc:""
    no_options
    (prefixes ["run"; "monitor"; "with"; "proxy"; "at"]
    @@ param ~name:"rollup-endpoint" ~desc:"" endpoint
    @@ prefixes ["and"; "sequencer"; "at"]
    @@ param ~name:"sequencer-endpoint" ~desc:"" endpoint
    @@ stop)
    (fun () _rollup_endpoint _sequencer_endpoint () ->
      let*! () =
        Dream.serve ~port:8555 @@ Dream.logger
        @@ Dream.router
             [
               Dream.get "/" (fun _ ->
                   let monitor = dummy_monitor () |> monitor_to_string in
                   Dream.json monitor);
             ]
      in
      return_unit)

(* List of program commands *)
let commands = [run_monitor]

let global_options = Tezos_clic.no_options

let executable_name = Filename.basename Sys.executable_name

let argv () = Array.to_list Sys.argv |> List.tl |> Stdlib.Option.get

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
      let devmode = Tezos_version_value.Bin_version.etherlink_version_string in
      Format.printf "%s\n" devmode ;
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

let () =
  let _ =
    Tezos_clic.(
      setup_formatter
        Format.std_formatter
        (if Unix.isatty Unix.stdout then Ansi else Plain)
        Short)
  in
  let _ =
    Tezos_clic.(
      setup_formatter
        Format.err_formatter
        (if Unix.isatty Unix.stderr then Ansi else Plain)
        Short)
  in
  Lwt.Exception_filter.(set handle_all_except_runtime) ;
  Lwt_main.run (dispatch (argv ())) |> handle_error
