(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

let get_node_endpoint args =
  let rec find_endpoint = function
    | x :: y :: _ when x = "--endpoint" || x = "-E" -> Some y
    | _ :: rest -> find_endpoint rest
    | [] -> None
  in
  Array.to_list args |> find_endpoint
  |> Option.value ~default:Parameters.default_node_endpoint

let run () =
  let open Lwt_result_syntax in
  let node_endpoint = get_node_endpoint Sys.argv in
  let daemon = Daemon.create ~node_endpoint in
  let* (_ : unit) = Daemon.run daemon in
  let*! () = Lwt_utils.never_ending () in
  return_unit

let () =
  let open Lwt_result_syntax in
  let main_promise =
    Lwt.catch run (function
        | Failure msg -> failwith "%s" msg
        | exn -> failwith "%s" (Printexc.to_string exn))
  in
  Stdlib.exit
    (Tezos_base_unix.Event_loop.main_run
       (let*! retcode =
          let*! r = Lwt_exit.wrap_and_exit main_promise in
          match r with
          | Ok () -> Lwt.return 0
          | Error errs ->
              Format.eprintf "%a" Error_monad.pp_print_trace errs ;
              Lwt.return 1
        in
        Format.pp_print_flush Format.err_formatter () ;
        Format.pp_print_flush Format.std_formatter () ;
        Lwt.return retcode))
