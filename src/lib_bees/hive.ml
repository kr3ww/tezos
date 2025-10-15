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
  module Htbl = Saturn.Htbl

  module String_key = struct
    type t = string

    let equal = String.equal

    let hash = Stdlib.Hashtbl.hash
  end

  type t = (string, worker) Htbl.t

  let create ~initial_size =
    let min_buckets = max 1 initial_size in
    Htbl.create ~hashed_type:(module String_key) ~min_buckets ()

  let find_opt tbl ~name = Htbl.find_opt tbl name

  let replace tbl ~name worker =
    (* Try to add new entry, or update existing one. Retry on concurrent
       modification with bounded spinning to avoid starving other domains. *)
    let rec spin attempts =
      if Htbl.try_add tbl name worker then true
      else if Htbl.try_set tbl name worker then true
      else if attempts >= 1_000 then false
      else (
        Domain.cpu_relax () ;
        spin (attempts + 1))
    in
    if not (spin 0) then
      (* After several failed CAS attempts, fall back to a blocking update. *)
      match Htbl.set_exn tbl name worker with
      | _ -> ()
      | exception Not_found -> ignore (Htbl.try_add tbl name worker)

  let remove tbl ~name = ignore (Htbl.try_remove tbl name)
end

type t = {
  workers : WorkerTbl.t;
  lwt_tasks_stream : (unit -> unit Lwt.t) Eio.Stream.t;
  clock : float Eio.Time.clock_ty Eio.Resource.t option Atomic.t;
}

let hive =
  {
    workers = WorkerTbl.create ~initial_size:64;
    lwt_tasks_stream = Eio.Stream.create max_int;
    clock = Atomic.make None;
  }

(* Initialize the [lwt_scheduler_loop] by running it in its own domain in the
   main Eio switch *)
let () =
  let lwt_scheduler_loop () =
    let rec loop () : [`Stop_daemon] =
      let lwt_closure = Eio.Stream.take hive.lwt_tasks_stream in
      (* The loop will run in the [Event_loop] main domain, so [Eio.run_lwt] is
         fine. *)
      Lwt_eio.run_lwt lwt_closure ;
      loop ()
    in
    loop ()
  in
  Tezos_base_unix.Event_loop.on_main_run (fun env switch ->
      Atomic.set hive.clock (Some env#clock) ;
      Eio.Fiber.fork_daemon ~sw:switch lwt_scheduler_loop)

let async_lwt = Eio.Stream.add hive.lwt_tasks_stream

let clock () =
  match Atomic.get hive.clock with
  | Some clock -> clock
  | None ->
      let clock = (Tezos_base_unix.Event_loop.env_exn ())#clock in
      let (_ : bool) = Atomic.compare_and_set hive.clock None (Some clock) in
      clock

exception Unknown_worker of string

let launch_worker (type worker) ?switch (worker : worker) ~bee_name ~domains
    worker_loop =
  let {workers; _} = hive in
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
  for i = 0 to domains - 1 do
    Eio.Fiber.fork_daemon ~sw:switch (fun () ->
        Eio.Domain_manager.run env#domain_mgr (fun () -> worker_loop i worker))
  done ;
  WorkerTbl.replace
    workers
    ~name:bee_name
    (Worker
       {worker; launched = Time.System.now (); subdomains = domains; switch})

let remove_worker bee_name =
  let {workers; _} = hive in
  WorkerTbl.remove workers ~name:bee_name

let get_error bee_name =
  let {workers; _} = hive in
  match WorkerTbl.find_opt workers ~name:bee_name with
  (* Note that this branch shouldn't be reachable, as this function is supposed
     to be called from within an existing worker loop. *)
  | None -> raise (Unknown_worker bee_name)
  | Some (Worker {switch; _}) -> Eio.Switch.get_error switch
