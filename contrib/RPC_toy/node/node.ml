(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 TriliTech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

(*
  Server running and accepting requests
  Endpoints:
    - '/sleep' - sleeps continuously, printing messages at regular intervals
*)

open Globals
open Cohttp_lwt_unix

let callback (_, con) req _body =
  (* Record connection established *)
  let con_string = Cohttp.Connection.to_string con ^ "\n%!" in
  Format.printf "Cohttp connection on %s\n%!" con_string ;
  (* Match given endpoint *)
  let uri = req |> Request.uri |> Uri.path in
  match uri with
  | "/sleep" ->
      (* Continuous sleep *)
      let rec get_busy () =
        let* () = Lwt_unix.sleep 1.0 in
        Format.printf "I slept @." ;
        get_busy ()
      in
      get_busy ()
  (* Unknown call *)
  | _ -> Server.respond_string ~status:`Not_found ~body:"Not found" ()

let start_server () =
  let server =
    Server.create
      ~mode:(`TCP (`Port port))
      (Server.make
         ~conn_closed:(fun _ -> Format.printf "Cohttp connection closed\n%!")
         ~sleep_fn:(fun _ -> Lwt_unix.sleep 1.0)
         ~callback
         ())
  in
  Printf.printf "Server running on port %d\n%!" port ;
  server

let () = Lwt_main.run (start_server ())
