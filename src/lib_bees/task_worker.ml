(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com       *)
(*                                                                           *)
(*****************************************************************************)

module Name = struct
  let base = ["task"]

  type t = string

  let encoding = Data_encoding.string

  let pp = Format.pp_print_string

  let equal = ( = )
end

type ('param, 'result) task = {
  name : string;
  on_completion : ('result -> unit) option;
  on_request : 'param -> 'result;
  param : 'param;
}

module Request = struct
  type ('a, 'b) t = Task : ('param, 'result) task -> ('result, 'error) t

  type view = string

  let encoding = Data_encoding.string

  let pp = Format.pp_print_string

  let view = function Task {name; _} -> "task(" ^ name ^ ")"
end

module Types = struct
  type parameters = unit

  type state = unit
end

module Worker = Worker.MakeSingle (Name) (Request) (Types)

type task_worker = Worker.infinite Worker.queue Worker.t

module Handlers : Worker.EIO_HANDLERS with type self = task_worker = struct
  type self = task_worker

  let on_request :
      self -> ('r, 'request_error) Request.t -> ('r, 'request_error) result =
   fun _ request ->
    match request with Task {on_request; param; _} -> Ok (on_request param)

  type launch_error

  let on_launch _ _ _ = Ok ()

  (* Return [Ok ()] in any case so that the worker does not crash if a request
     fails. *)
  let on_error _ _ _ _ = Ok ()

  let on_completion _ req res _ =
    match req with Request.Task {on_completion = Some f; _} -> f res | _ -> ()

  let on_no_request _ = ()

  let on_close _ = ()
end

type 'a message_error = 'a Worker.message_error =
  | Closed of error list option
  | Request_error of 'a
  | Any of exn

(* This is a conservative limit that aims to fit all machines, without
     overloading it. *)
let default_max_domains = max (min (Domain.recommended_domain_count () / 2) 8) 1

let number_of_domains = default_max_domains

(* Maximum number of launch retries before giving up *)
let max_launch_retries = 5

(* [last_successful_domains] tracks the last successfully launched domain
  count. [next_attempt_domains] stores the domain count for the next launch
  attempt. Both must only be accessed while holding [worker_lock]. *)
let last_successful_domains = ref default_max_domains

let next_attempt_domains = ref default_max_domains

let rec is_worker_launch_resource_error = function
  | Unix.Unix_error (Unix.ENOMEM, _, _) -> true
  | Eio.Exn.Multiple trace ->
      List.exists (fun (exn, _) -> is_worker_launch_resource_error exn) trace
  | _ -> false

let rec launch_worker_with_domains table domains retry_count =
  if retry_count > max_launch_retries then
    Stdlib.failwith "Failed to launch worker: maximum retries exceeded" ;
  match
    try
      Ok
        (Worker.launch_eio
           ~domains
           table
           ~name:"shared task worker"
           ()
           (module Handlers))
    with exn -> Error exn
  with
  | Ok (Ok w) ->
      (* Update domain tracking only after successful worker creation. *)
      last_successful_domains := domains ;
      next_attempt_domains := domains ;
      w
  | Ok (Error _) -> assert false
  | Error exn -> (
      match exn with
      | Invalid_argument msg
        when String.equal msg "Can't resolve already-resolved promise" ->
          let bt = Printexc.get_raw_backtrace () in
          Hive.async_lwt (fun () ->
              Task_worker_events.(
                emit
                  promise_double_resolution_detected
                  (Printexc.to_string exn, Printexc.raw_backtrace_to_string bt))) ;
          Hive.async_lwt (fun () ->
              Task_worker_events.(
                emit worker_launch_failed (Printexc.to_string exn, domains))) ;
          raise exn
      | _ ->
          Hive.async_lwt (fun () ->
              Task_worker_events.(
                emit worker_launch_failed (Printexc.to_string exn, domains))) ;
          if domains > 1 && is_worker_launch_resource_error exn then (
            let next_domains = max 1 (domains / 2) in
            next_attempt_domains := next_domains ;
            let delay_seconds = 0.100 *. (2. ** float_of_int retry_count) in
            Eio.Time.sleep (Hive.clock ()) delay_seconds ;
            Hive.async_lwt (fun () ->
                Task_worker_events.(emit worker_retrying next_domains)) ;
            launch_worker_with_domains table next_domains (retry_count + 1))
          else raise exn)

let make_worker () =
  let table = Worker.create_table Queue in
  if !last_successful_domains < default_max_domains then
    next_attempt_domains :=
      min
        default_max_domains
        (max !next_attempt_domains (!last_successful_domains + 1)) ;
  Eio.Lazy.from_fun ~cancel:`Protect @@ fun () ->
  launch_worker_with_domains table !next_attempt_domains 0

let worker_lock = Mutex.create ()

let worker = ref (make_worker ())

let worker_instance : task_worker option ref = ref None

(* [get_worker] returns a worker instance, creating it if it doesn't exist.
   Access is protected by a mutex to prevent race conditions from multiple
   domains. The worker launch routine already performs its own retry logic, so
   this function simply propagates failures. *)
let get_worker () =
  Mutex.lock worker_lock ;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock worker_lock)
    (fun () ->
      match !worker_instance with
      | Some w -> w
      | None ->
          let w =
            try Eio.Lazy.force !worker
            with exn ->
              worker := make_worker () ;
              raise exn
          in
          worker_instance := Some w ;
          w)

let shutdown () =
  Mutex.lock worker_lock ;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock worker_lock)
    (fun () ->
      Hive.async_lwt (fun () -> Task_worker_events.(emit shutdown_enter ())) ;
      match !worker_instance with
      | None -> ()
      | Some w ->
          Worker.shutdown_eio w ;
          worker := make_worker () ;
          worker_instance := None ;
          Hive.async_lwt (fun () -> Task_worker_events.(emit shutdown_exit ())))

let launch_task_and_wait name on_request ?on_completion param =
  let r = Request.Task {name; on_request; param; on_completion} in
  try Worker.Queue.push_request_and_wait_eio (get_worker ()) r
  with exn ->
    (match exn with Eio.Cancel.Cancelled _ -> raise exn | _ -> ()) ;
    (* Either we could not obtain a worker instance or push/wait on the
       request raised; resolve the promise with the captured error. *)
    let promise, resolver = Eio.Promise.create () in
    Eio.Promise.resolve resolver (Error (Any exn)) ;
    promise

let launch_tasks_and_wait ?(max_fibers = max_int) name func ?on_completion args
    =
  Eio.Fiber.List.map
    ~max_fibers
    (fun arg ->
      launch_task_and_wait name ?on_completion func arg |> Eio.Promise.await)
    args

let launch_task name on_request ?on_completion param =
  let r = Request.Task {name; on_request; param; on_completion} in
  try Worker.Queue.push_request_eio (get_worker ()) r
  with exn ->
    (match exn with Eio.Cancel.Cancelled _ -> raise exn | _ -> ()) ;
    Hive.async_lwt (fun () ->
        Task_worker_events.(emit task_launch_failed (Printexc.to_string exn))) ;
    false
