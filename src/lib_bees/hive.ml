(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

type worker =
  | Worker : {
      worker : _;
      launched : float;
      switch : Eio.Switch.t;
      subdomains : int;
    }
      -> worker

(* workers table  module*)
module WorkerTbl = struct
  module Htbl = Saturn.Htbl

  type t = (string, worker) Htbl.t

  (* Creates an empty HashTable with the specified initial size *)
  let create ~initial_size =
    let min_buckets = max 1 initial_size in
    Htbl.create ~hashed_type:(module String) ~min_buckets ()

  let find_opt tbl ~name = Htbl.find_opt tbl name

  (* Tries to add a new (string, worker) pair to the table. If the key already exists, it updates the value. *)
  let replace tbl ~name worker =
    if Htbl.try_add tbl name worker then ()
    else if Htbl.try_set tbl name worker then ()
    else (* unreachable *)
      assert false
end

type runtime = {env : Eio_unix.Stdenv.base; switch : Eio.Switch.t}

type main_job =
  | Job : {
      run : unit -> 'a;
      resolver : ('a, exn) result Eio.Promise.u;
    }
      -> main_job

type t = {
  workers : WorkerTbl.t;
  runtime : runtime;
  lwt_tasks_stream : (unit -> unit Lwt.t) Eio.Stream.t;
  main_jobs : main_job Eio.Stream.t;
}

(** This arbitrary value aims to limit the number of elements that can be
   accumulated in the [lwt_tasks_stream] closure buffer. The upper bound is not
   expected to be reached but it is set to high value to avoid Eio.Stream.push
   to be blocking if reached at some point. *)

let tasks_stream_max_size = 16_384

(** adds a new task to the lwt_tasks_stream *)
let async_lwt hive = Eio.Stream.add hive.lwt_tasks_stream

(** forks an Eio fiber on the hive's switch *)
let async hive = Eio.Fiber.fork ~sw:hive.runtime.switch

let create ~env ~switch =
  let hive =
    {
      workers = WorkerTbl.create ~initial_size:64;
      runtime = {env; switch};
      lwt_tasks_stream = Eio.Stream.create tasks_stream_max_size;
      main_jobs = Eio.Stream.create max_int;
    }
  in

  (* Initalize the schedulers loop and runs Lwt promises submitted by [async_lwt].*)
  Eio.Fiber.fork_daemon ~sw:switch (fun () ->
      let rec loop () : [`Stop_daemon] =
        let closure = Eio.Stream.take hive.lwt_tasks_stream in
        (* The loop is run in the main domain so [Lwt_eio.run_lwt] is fine.   *)
        Lwt_eio.run_lwt closure ;
        loop ()
      in
      loop ()) ;
  (* runs and resolves main jobs submitted by [run_on_main] *)
  Eio.Fiber.fork_daemon ~sw:switch (fun () ->
      let rec loop () : [`Stop_daemon] =
        let (Job {run; resolver}) = Eio.Stream.take hive.main_jobs in
        let outcome =
          match run () with value -> Ok value | exception exn -> Error exn
        in
        Eio.Promise.resolve resolver outcome ;
        loop ()
      in
      loop ()) ;

  hive

(* creates and awaits Eio promises for the main jobs*)
let run_on_main hive f =
  let promise, resolver = Eio.Promise.create () in
  Eio.Stream.add hive.main_jobs (Job {run = f; resolver}) ;
  match Eio.Promise.await promise with
  | Ok value -> value
  | Error exn -> raise exn

exception Unknown_worker of string

let launch_worker hive (type worker) ?switch (worker : worker) ~bee_name
    ~domains worker_loop =
  let env = hive.runtime.env in

  (* The fibers created by [fork_daemon] will be cancelled by the switch used
     once the switch has finished processing all non-daemon fibers.

     If you create a switch here with [Switch.run] the daemon will be created
     and the switch will return, immediately freeing resources attached and
     making the worker inoperative.

     From the Eio.Switch documentation:
     > Any function creating resources that outlive [the switch] needs to be
     > given a switch by its caller.

     If no switch is provided, we use the hive's main switch, which will only be cancelled when the entire hive is shutting down, ensuring that the worker remains operational until then.
  *)
  let switch = Option.value switch ~default:hive.runtime.switch in
  for i = 0 to domains - 1 do
    (Printf.printf "in domain loop %d\n" domains);
    Eio.Fiber.fork_daemon ~sw:switch (fun () ->
        Eio.Domain_manager.run env#domain_mgr (fun () -> worker_loop i worker))
  done ;
  WorkerTbl.replace
    hive.workers
    ~name:bee_name
    (Worker
       {worker; launched = Unix.gettimeofday (); switch; subdomains = domains})

let get_error hive bee_name =
  match WorkerTbl.find_opt hive.workers ~name:bee_name with
  | Some (Worker {switch; _}) ->
      Eio.Switch.get_error switch
      (* Note that this branch shouldn't be reachable, as this function is supposed
     to be called from within an existing worker loop. *)
  | None -> raise (Unknown_worker bee_name)

let clock hive = hive.runtime.env#clock

(* Process-wide default hive — set once by the application at startup. *)
let default_hive : t option ref = ref None

let set_default h = default_hive := Some h

let get_default () =
  match !default_hive with
  | Some h -> h
  | None ->
      failwith
        "Hive.get_default: no default hive set. Call Hive.set_default (or \
         Task_worker.init) first."
