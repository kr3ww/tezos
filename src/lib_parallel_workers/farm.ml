(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Events = struct
  include Internal_event.Simple

  let section = ["worker"; "farm"]

  let init =
    declare_0
      ~section
      ~name:"init"
      ~msg:"initializing worker farm"
      ~level:Notice
      ()

  let already_initialized =
    declare_0
      ~section
      ~name:"already_initialized"
      ~msg:"worker farm already initialized"
      ~level:Warning
      ()

  let not_initialized =
    declare_0
      ~section
      ~name:"not_initialized"
      ~msg:"worker farm not initialized"
      ~level:Error
      ()
end

type worker =
  | Worker : {
      worker : _;
      launched : Time.System.t;
      switch : Eio.Switch.t;
      subdomains : int;
    }
      -> worker

type t = {
  env : Eio_unix.Stdenv.base;
  main_switch : Eio.Switch.t;
  workers : worker String.Hashtbl.t;
}

let farm_singleton = ref None

let create_farm ~env ~sw () =
  (Lwt_eio.run_lwt_in_main @@ Events.(emit init)) ;
  match !farm_singleton with
  | None ->
      let farm = {workers = String.Hashtbl.create 64; env; main_switch = sw} in
      farm_singleton := Some farm ;
      farm
  | Some farm ->
      (Lwt_eio.run_lwt_in_main @@ fun () -> Events.(emit already_initialized) ()) ;
      farm

let main_run_eio promise =
  Eio_main.run @@ fun env ->
  Eio.Switch.run @@ fun switch ->
  let _farm = create_farm ~env ~sw:switch () in
  Eio.Promise.await promise

let main_run promise =
  Eio_main.run @@ fun env ->
  Lwt_eio.with_event_loop ~clock:env#clock @@ fun () ->
  Eio.Switch.run @@ fun switch ->
  let _farm = create_farm ~env ~sw:switch () in
  Lwt_eio.Promise.await_lwt promise

let launch_worker (type worker) (worker : worker) worker_name domains
    worker_loop =
  match !farm_singleton with
  | None ->
      (Lwt_eio.run_lwt_in_main @@ fun () -> Events.(emit not_initialized) ()) ;
      exit 1
  | Some t ->
      for i = 0 to domains - 1 do
        Eio.Fiber.fork_daemon ~sw:t.main_switch (fun () ->
            Eio.Domain_manager.run t.env#domain_mgr (fun () ->
                worker_loop i worker))
      done ;
      String.Hashtbl.add
        t.workers
        worker_name
        (Worker
           {
             worker;
             launched = Time.System.now ();
             subdomains = domains;
             switch = t.main_switch;
           })

let get_error worker_name =
  match !farm_singleton with
  | None ->
      (Lwt_eio.run_lwt_in_main @@ fun () -> Events.(emit not_initialized) ()) ;
      exit 1
  | Some t -> (
      match String.Hashtbl.find_opt t.workers worker_name with
      | None -> assert false
      | Some (Worker {switch; _}) -> Eio.Switch.get_error switch)
