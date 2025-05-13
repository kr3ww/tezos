(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

type worker =
  | Worker : {
      worker : _;
      launched : Time.System.t;
      switch : Eio.Switch.t;
      subdomains : int;
    }
      -> worker

module WorkerTbl = struct
  type t = worker String.Hashtbl.t

  let create ~initial_size = String.Hashtbl.create initial_size

  let find_opt tbl ~name = String.Hashtbl.find_opt tbl name
end

type t = {
  mutable started : bool; (* TODO *)
  workers : WorkerTbl.t;
  lwt_tasks_stream : (unit -> unit Lwt.t) Eio.Stream.t;
}

let lwt_scheduler_loop stream () =
  let rec loop () : [`Stop_daemon] =
    Eio.Fiber.yield () ;
    try
      let lwt_closure = Eio.Stream.take stream in
      Lwt_eio.run_lwt_in_main @@ lwt_closure ;
      loop ()
    with _ -> `Stop_daemon
  in
  loop ()

let hive =
  {
    started = false;
    workers = WorkerTbl.create ~initial_size:64;
    lwt_tasks_stream = Eio.Stream.create max_int;
  }

let run_lwt_in_main f = Eio.Stream.add hive.lwt_tasks_stream f

exception Unknown_worker of string

let launch_worker (type worker) ?switch (worker : worker) ~bee_name ~domains
    worker_loop =
  let {started; workers; lwt_tasks_stream} = hive in
  let env = Tezos_base_unix.Event_loop.env_exn () in

  (* The fibers created by [fork_daemon] will be cancelled by the switch used
     once the switch has finished processing all non-daemon fibers.

     If you create a switch here with [Switch.run] the daemon will be created
     and the switch will return, immediately freeing resources attached and
     making the worker inoperative.

     From the Eio.Switch documentation:
     > Any function creating resources that outlive [the switch] needs to be
     > given a switch by its caller.

     The Event_loop's main switch is meant to be a switch available during
     the whole life of your main process, so you can use it by default.
  *)
  let switch =
    match switch with
    | Some switch -> switch
    | None -> Tezos_base_unix.Event_loop.main_switch_exn ()
  in
  if not started then (
    hive.started <- true ;
    Eio.Fiber.fork_daemon ~sw:switch (fun () ->
        Eio.Domain_manager.run
          env#domain_mgr
          (lwt_scheduler_loop lwt_tasks_stream))) ;

  for i = 0 to domains - 1 do
    Eio.Fiber.fork_daemon ~sw:switch (fun () ->
        Eio.Domain_manager.run env#domain_mgr (fun () -> worker_loop i worker))
  done ;
  String.Hashtbl.add
    workers
    bee_name
    (Worker
       {worker; launched = Time.System.now (); subdomains = domains; switch})

let get_error bee_name =
  let {workers; _} = hive in
  match WorkerTbl.find_opt workers ~name:bee_name with
  (* Note that this branch shouldn't be reachable, as this function is supposed
     to be called from within an existing worker loop. *)
  | None -> raise (Unknown_worker bee_name)
  | Some (Worker {switch; _}) -> Eio.Switch.get_error switch
