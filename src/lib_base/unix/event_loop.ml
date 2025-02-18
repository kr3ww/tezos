(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

type t = {env : Eio_unix.Stdenv.base; main_switch : Eio.Switch.t}

let instance = ref None

exception Not_initialized

let env () = Option.map (fun {env; _} -> env) !instance

let env_exn () =
  match env () with None -> raise Not_initialized | Some env -> env

let main_switch () = Option.map (fun {main_switch; _} -> main_switch) !instance

let main_switch_exn () =
  match main_switch () with
  | None -> raise Not_initialized
  | Some main_switch -> main_switch

let init_eio_loop ~env ~sw () =
  match !instance with
  | None -> instance := Some {env; main_switch = sw}
  | Some _instance -> ()

let main_run promise =
  Eio_main.run @@ fun env ->
  Lwt_eio.with_event_loop ~clock:env#clock @@ fun () ->
  Eio.Switch.run @@ fun switch ->
  init_eio_loop ~env ~sw:switch () ;
  Lwt_eio.Promise.await_lwt promise
