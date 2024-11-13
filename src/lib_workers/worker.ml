(*****************************************************************************)

(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2018 Dynamic Ledger Solutions, Inc. <contact@tezos.com>     *)
(* Copyright (c) 2018-2021 Nomadic Labs, <contact@nomadic-labs.com>          *)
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

module NoLwt = struct
  module Legacy = Lwt

  module Lwt = struct
    type 'a u = 'a Eio.Promise.u

    let return x = x

    let return_error x = return (Error x)

    let _return_ok x = return (Ok x)

    let _return_false = return false

    let _return_true = return true

    (* val try_bind :
        (unit -> 'a t) -> ('a -> 'b t) -> (exn -> 'b t) -> 'b t *)
    let try_bind (f : unit -> 'a) (f' : 'a -> 'b) (h : exn -> 'b) =
      let a = try Ok (f ()) with exn -> Error exn in
      match a with Error exn -> h exn | Ok a -> f' a

    let wait () = Eio.Promise.create ()

    let wakeup_later u v =
      if Eio.Promise.try_resolve u v then ()
      else raise (Invalid_argument "Lwt.wakeup_later: already resolved")

    let catch f h = try_bind f (fun x -> return x) h

    let ignore_result = ignore
  end

  module Lwt_pipe = struct
    exception Closed = Lwt_pipe.Closed

    module Bounded = struct
      type 'a t = {mutable closed : bool; queue : 'a Eio.Stream.t}

      let push t x = Eio.Stream.add t.queue x

      let pop_all_now t =
        let rec pop acc =
          if Eio.Stream.is_empty t.queue then List.rev acc
          else pop (Eio.Stream.take t.queue :: acc)
        in
        pop []

      let pop t = Eio.Stream.take_nonblocking t.queue

      let pop_with_timeout _ (t : 'a t) : 'a option = pop t

      let peek_all_now (_ : 'a t) = assert false

      let length t = Eio.Stream.length t.queue

      let close t = t.closed <- true

      let is_closed s = s.closed

      let create ~max_size ~compute_size:_ () =
        {closed = false; queue = Eio.Stream.create max_size}
    end

    module Unbounded = struct
      type 'a t = {mutable closed : bool; queue : 'a Eio.Stream.t}

      let push t elt = Eio.Stream.add t.queue elt

      let pop_all_now t =
        let rec pop acc =
          if Eio.Stream.is_empty t.queue then List.rev acc
          else pop (Eio.Stream.take t.queue :: acc)
        in
        pop []

      let pop t = Eio.Stream.take_nonblocking t.queue

      let pop_with_timeout _ t = pop t

      let peek_all_now (_ : 'a t) = assert false

      let length t = Eio.Stream.length t.queue

      let close t = t.closed <- true

      let is_closed t = t.closed

      let create () = {closed = false; queue = Eio.Stream.create Int.max_int}
    end
  end

  module Lwt_dropbox = struct
    include Lwt_dropbox

    type 'a t = {mutable closed : bool; queue : 'a Eio.Stream.t}

    let peek t =
      if Eio.Stream.is_empty t.queue then None
      else
        let elt = Eio.Stream.take t.queue in
        Eio.Stream.add t.queue elt ;
        Some elt

    let put t x = Eio.Stream.add t.queue x

    let take t = Eio.Stream.take t.queue

    let take_with_timeout _ t = Some (take t)

    let close t = t.closed <- true

    let create () = {closed = false; queue = Eio.Stream.create 1}
  end

  module Lwt_syntax = struct
    include Lwt_syntax

    let ( let* ) x f = f (Lwt_eio.Promise.await_lwt x)

    let _return_some x = Some x

    let return_unit = Lwt.return ()
  end

  module Lwt_result_syntax = struct
    include Lwt_result_syntax

    let ( let*! ) x f = f (Lwt_eio.Promise.await_lwt x)

    let return x = Ok x

    let return_unit = return ()
  end

  module Error_monad = struct
    include Error_monad

    (* val protect_result : ?canceler:Lwt_canceler.t -> (unit -> 'a Lwt.t) ->
       ('a, exn) result Legacy*)
    let _protect_result ?canceler:_ f = try Ok (f ()) with exn -> Error exn
  end

  module Lwt_utils = struct
    include Lwt_utils

    let worker ~sw name ~on_event ~run ~cancel =
      Eio.traceln "worker %s%!" name ;

      let on_event name f =
        Eio.traceln "on_event %s" name ;
        Lwt_eio.run_lwt (fun () -> on_event name f)
      in
      let stop, stopper = Eio.Promise.create () in
      let fail e =
        Eio.traceln "fail %s" (Printexc.to_string e) ;
        on_event
          name
          (`Failed (Printf.sprintf "Exception: %s" (Printexc.to_string e))) ;
        cancel ()
      in
      on_event name `Started ;
      Eio.traceln "run %s" name ;
      let p =
        Eio.Fiber.fork_promise ~sw (fun () ->
            try
              run () ;
              Eio.Promise.resolve stopper () ;
              Eio.Promise.await stop ;
              on_event name `Ended
            with e -> fail e)
      in

      Eio.traceln "worker %s done%!" name ;
      p

    let worker name ~on_event ~run ~cancel =
      Eio.Cancel.protect (fun () -> worker name ~on_event ~run ~cancel)
  end
end

open NoLwt

(** An error returned when trying to communicate with a worker that
    has been closed.*)
type worker_name = {base : string; name : string}

module type T = sig
  module Name : Worker_intf.NAME

  module Request : Worker_intf.REQUEST

  module Types : Worker_intf.TYPES

  (** A handle to a specific worker, parameterized by the type of
      internal message buffer. *)
  type 'kind t

  (** A handle to a table of workers. *)
  type 'kind table

  (** Internal buffer kinds used as parameters to {!t}. *)
  type 'a queue

  and bounded

  and infinite

  type dropbox

  type 'a message_error =
    | Closed of error list option
    | Request_error of 'a
    | Any of exn

  (** Supported kinds of internal buffers. *)
  type _ buffer_kind =
    | Queue : infinite queue buffer_kind
    | Bounded : {size : int} -> bounded queue buffer_kind
    | Dropbox : {
        merge :
          dropbox t -> any_request -> any_request option -> any_request option;
      }
        -> dropbox buffer_kind

  and any_request = Any_request : _ Request.t -> any_request

  (** Create a table of workers. *)
  val create_table : 'kind buffer_kind -> 'kind table

  (** The callback handlers specific to each worker instance. *)
  module type HANDLERS = sig
    (** Placeholder replaced with {!t} with the right parameters
        provided by the type of buffer chosen at {!launch}.*)
    type self

    type launch_error

    (** Builds the initial internal state of a worker at launch.
        It is possible to initialize the message queue.
        Of course calling {!state} will fail at that point. *)
    val on_launch :
      self ->
      Name.t ->
      Types.parameters ->
      (Types.state, launch_error) result Legacy.t

    (** The main request processor, i.e. the body of the event loop. *)
    val on_request :
      self ->
      ('a, 'request_error) Request.t ->
      ('a, 'request_error) result Legacy.t

    (** Called when no request has been made before the timeout, if
        the parameter has been passed to {!launch}. *)
    val on_no_request : self -> unit Legacy.t

    (** A function called when terminating a worker. *)
    val on_close : self -> unit Legacy.t

    (** A function called at the end of the worker loop in case of an
        abnormal error. This function can handle the error by
        returning [Ok ()], or leave the default unexpected error
        behaviour by returning its parameter. A possibility is to
        handle the error for ad-hoc logging, and still use
        {!trigger_shutdown} to kill the worker. *)
    val on_error :
      self ->
      Worker_types.request_status ->
      ('a, 'request_error) Request.t ->
      'request_error ->
      unit tzresult Legacy.t

    (** A function called at the end of the worker loop in case of a
        successful treatment of the current request. *)
    val on_completion :
      self ->
      ('a, 'request_error) Request.t ->
      'a ->
      Worker_types.request_status ->
      unit Legacy.t
  end

  (** Creates a new worker instance.
      Parameter [queue_size] not passed means unlimited queue. *)
  val launch :
    'kind table ->
    ?timeout:Time.System.Span.t ->
    Name.t ->
    Types.parameters ->
    (module HANDLERS
       with type self = 'kind t
        and type launch_error = 'launch_error) ->
    ('kind t, 'launch_error) result Legacy.t

  (** Triggers a worker termination and waits for its completion.
      Cannot be called from within the handlers.  *)
  val shutdown : _ t -> unit Legacy.t

  module type BOX = sig
    type t

    val put_request : t -> ('a, 'request_error) Request.t -> unit

    val put_request_and_wait :
      t ->
      ('a, 'request_error) Request.t ->
      ('a, 'request_error message_error) result Legacy.t
  end

  module type QUEUE = sig
    type 'a t

    val push_request_and_wait :
      'q t ->
      ('a, 'request_error) Request.t ->
      ('a, 'request_error message_error) result Legacy.t

    val eio_push_request_and_wait :
      'q t -> ('a, 'request_error) Request.t -> unit

    val push_request : 'q t -> ('a, 'request_error) Request.t -> bool Legacy.t

    val pending_requests : 'a t -> (Time.System.t * Request.view) list

    val pending_requests_length : 'a t -> int
  end

  module Dropbox : sig
    include BOX with type t := dropbox t
  end

  module Queue : sig
    include QUEUE with type 'a t := 'a queue t

    (** Adds a message to the queue immediately. *)
    val push_request_now :
      infinite queue t -> ('a, 'request_error) Request.t -> unit
  end

  (** Exports the canceler to allow cancellation of other tasks when this
      worker is shut down or when it dies. *)
  val canceler : _ t -> Lwt_canceler.t

  (** Triggers a worker termination. *)
  val trigger_shutdown : _ t -> unit

  (** Access the internal state, once initialized. *)
  val state : _ t -> Types.state

  val with_state :
    _ t ->
    (Types.state -> (unit, 'b) result Legacy.t) ->
    (unit, 'b) result Legacy.t

  (** Introspect the message queue, gives the times requests were pushed. *)
  val pending_requests : _ queue t -> (Time.System.t * Request.view) list

  (** Get the running status of a worker. *)
  val status : _ t -> Worker_types.worker_status

  (** Get the request being treated by a worker.
      Gives the time the request was pushed, and the time its
      treatment started. *)
  val current_request :
    _ t -> (Time.System.t * Time.System.t * Request.view) option

  val information : _ t -> Worker_types.worker_information

  (** Lists the running workers in this group. *)
  val list : 'a table -> (Name.t * 'a t) list

  (** [find_opt table n] is [Some worker] if the [worker] is in the [table] and
      has name [n]. *)
  val find_opt : 'a table -> Name.t -> 'a t option
end

module Make_internal
    (Name : Worker_intf.NAME)
    (Request : Worker_intf.REQUEST)
    (Types : Worker_intf.TYPES)
    (Worker_events : Worker_events.S
                       with type view = Request.view
                        and type critical_error = tztrace) =
struct
  module Name = Name
  module Request = Request
  module Types = Types

  module Nametbl = Hashtbl.MakeSeeded (struct
    type t = Name.t

    (* See [src/lib_base/tzPervasives.ml] for an explanation *)
    [@@@ocaml.warning "-32"]

    let hash = Hashtbl.seeded_hash

    let seeded_hash = Hashtbl.seeded_hash

    [@@@ocaml.warning "+32"]

    let equal = Name.equal
  end)

  let base_name = String.concat "-" Name.base

  type 'a message_error =
    | Closed of error list option
    | Request_error of 'a
    | Any of exn

  type message =
    | Message :
        ('a, 'b) Request.t * ('a, 'b message_error) result Lwt.u option
        -> message

  type 'a queue

  and bounded

  and infinite

  type dropbox

  type _ buffer_kind =
    | Queue : infinite queue buffer_kind
    | Bounded : {size : int} -> bounded queue buffer_kind
    | Dropbox : {
        merge :
          dropbox t -> any_request -> any_request option -> any_request option;
      }
        -> dropbox buffer_kind

  and any_request = Any_request : _ Request.t -> any_request

  and _ buffer =
    | Queue_buffer :
        (Time.System.t * message) Lwt_pipe.Unbounded.t
        -> infinite queue buffer
    | Bounded_buffer :
        (Time.System.t * message) Lwt_pipe.Bounded.t
        -> bounded queue buffer
    | Dropbox_buffer : (Time.System.t * message) Lwt_dropbox.t -> dropbox buffer

  and 'kind t = {
    timeout : Time.System.Span.t option;
    parameters : Types.parameters;
    mutable (* only for init *) worker : unit Eio.Promise.or_exn;
    mutable (* only for init *) state : Types.state option;
    buffer : 'kind buffer;
    canceler : Eio.Switch.t * Lwt_canceler.t;
    (* Lwt_canceler.t; *)
    name : Name.t;
    id : int;
    mutable status : Worker_types.worker_status;
    mutable current_request :
      (Time.System.t * Time.System.t * Request.view) option;
    table : 'kind table;
  }

  and 'kind table = {
    buffer_kind : 'kind buffer_kind;
    mutable last_id : int;
    instances : 'kind t Nametbl.t;
  }

  let extract_status_errors w =
    match w.status with
    | Worker_types.Launching _ | Running _ | Closing _ -> None
    | Closed (_, _, errs) -> errs

  let queue_item ?u r = (Time.System.now (), Message (r, u))

  let drop_request w merge message_box request =
    try
      match
        match Lwt_dropbox.peek message_box with
        | None -> merge w (Any_request request) None
        | Some (_, Message (old, _)) ->
            Lwt.ignore_result (Lwt_dropbox.take message_box) ;
            merge w (Any_request request) (Some (Any_request old))
      with
      | None -> ()
      | Some (Any_request neu) ->
          Lwt_dropbox.put message_box (Time.System.now (), Message (neu, None))
    with Lwt_dropbox.Closed -> ()

  let drop_request_and_wait w message_box request =
    let t, u = Lwt.wait () in
    Lwt.catch
      (fun () ->
        Lwt_dropbox.put message_box (queue_item ~u request) ;
        Eio.Promise.await t)
      (function
        | Lwt_dropbox.Closed ->
            Lwt.return_error (Closed (extract_status_errors w))
        | exn ->
            (* [Lwt_dropbox.put] can only raise [Closed] which is caught above. *)
            Lwt.return_error (Any exn))

  module type BOX = sig
    type t

    val put_request : t -> ('a, 'request_error) Request.t -> unit

    val put_request_and_wait :
      t ->
      ('a, 'request_error) Request.t ->
      ('a, 'request_error message_error) result Legacy.t
  end

  module type QUEUE = sig
    type 'a t

    val push_request_and_wait :
      'q t ->
      ('a, 'request_error) Request.t ->
      ('a, 'request_error message_error) result Legacy.t

    val eio_push_request_and_wait :
      'q t -> ('a, 'request_error) Request.t -> unit

    val push_request : 'q t -> ('a, 'request_error) Request.t -> bool Legacy.t

    val pending_requests : 'a t -> (Time.System.t * Request.view) list

    val pending_requests_length : 'a t -> int
  end

  module Dropbox = struct
    let put_request (w : dropbox t) request =
      let (Dropbox {merge}) = w.table.buffer_kind in
      let (Dropbox_buffer message_box) = w.buffer in
      drop_request w merge message_box request

    let put_request_and_wait (w : dropbox t) request =
      let (Dropbox_buffer message_box) = w.buffer in
      Lwt_eio.Promise.await_eio @@ Eio.Promise.create_resolved
      @@ drop_request_and_wait w message_box request
  end

  module Queue = struct
    let push_request (type a) (w : a queue t) request =
      match w.buffer with
      | Queue_buffer message_queue ->
          if Lwt_pipe.Unbounded.is_closed message_queue then
            Lwt_eio.Promise.await_eio @@ Eio.Promise.create_resolved true
          else (
            Lwt_pipe.Unbounded.push message_queue (queue_item request) ;
            (* because pushing on an unbounded pipe is immediate, we return within
               Lwt explicitly for compatibility with the other case *)
            Lwt_eio.Promise.await_eio @@ Eio.Promise.create_resolved true)
      | Bounded_buffer message_queue ->
          if Lwt_pipe.Bounded.is_closed message_queue then
            Lwt_eio.Promise.await_eio @@ Eio.Promise.create_resolved true
          else (
            Lwt_pipe.Bounded.push message_queue (queue_item request) ;
            Lwt_eio.Promise.await_eio @@ Eio.Promise.create_resolved true)

    let push_request_now (w : infinite queue t) request =
      let (Queue_buffer message_queue) = w.buffer in
      if Lwt_pipe.Unbounded.is_closed message_queue then ()
      else Lwt_pipe.Unbounded.push message_queue (queue_item request)

    let push_request_and_wait (type a) (w : a queue t) request =
      Lwt_eio.Promise.await_eio
      @@
      match w.buffer with
      | Queue_buffer message_queue -> (
          try
            let t, u = Lwt.wait () in
            Lwt_pipe.Unbounded.push message_queue (queue_item ~u request) ;
            t
          with Lwt_pipe.Closed ->
            Eio.Promise.create_resolved
            @@ Lwt.return_error (Closed (extract_status_errors w)))
      | Bounded_buffer message_queue ->
          let t, u = Lwt.wait () in
          Lwt.try_bind
            (fun () ->
              Lwt_pipe.Bounded.push message_queue (queue_item ~u request))
            (fun () -> t)
            (function
              | Lwt_pipe.Closed ->
                  Eio.Promise.create_resolved
                  @@ Lwt.return_error (Closed (extract_status_errors w))
              | exn -> Eio.Promise.create_resolved @@ Lwt.return_error (Any exn))

    let eio_push_request_and_wait (type a) (w : a queue t) request =
      Eio.traceln "eio_push_request_and_wait\n%!" ;
      Eio.traceln "request: %a\n%!" Request.pp (Request.view request) ;
      match w.buffer with
      | Queue_buffer message_queue ->
          Eio.traceln
            "UQueue size = %d%!"
            (Lwt_pipe.Unbounded.length message_queue) ;

          Lwt_pipe.Unbounded.push message_queue (queue_item request) ;

          Eio.traceln
            "UQueue size = %d%!"
            (Lwt_pipe.Unbounded.length message_queue)
      | Bounded_buffer message_queue ->
          Eio.traceln
            "Queue size = %d%!"
            (Lwt_pipe.Bounded.length message_queue) ;
          Lwt_pipe.Bounded.push message_queue (queue_item request) ;
          Eio.traceln
            "Queue size = %d%!"
            (Lwt_pipe.Bounded.length message_queue)

    let pending_requests (type a) (w : a queue t) =
      let peeked =
        try
          match w.buffer with
          | Queue_buffer message_queue ->
              Lwt_pipe.Unbounded.peek_all_now message_queue
          | Bounded_buffer message_queue ->
              Lwt_pipe.Bounded.peek_all_now message_queue
        with Lwt_pipe.Closed -> []
      in
      List.map (function t, Message (req, _) -> (t, Request.view req)) peeked

    let pending_requests_length (type a) (w : a queue t) =
      let pipe_length (type a) (q : a buffer) =
        match q with
        | Queue_buffer queue -> Lwt_pipe.Unbounded.length queue
        | Bounded_buffer queue -> Lwt_pipe.Bounded.length queue
        | Dropbox_buffer _ -> 1
      in
      pipe_length w.buffer
  end

  let close (type a) (w : a t) =
    let wakeup = function
      | _, Message (_, Some u) ->
          Lwt.wakeup_later u (Error (Closed (extract_status_errors w)))
      | _, Message (_, None) -> ()
    in
    let close_queue message_queue =
      let messages = Lwt_pipe.Bounded.pop_all_now message_queue in
      List.iter wakeup messages ;
      Lwt_pipe.Bounded.close message_queue
    in
    let close_unbounded_queue message_queue =
      let messages = Lwt_pipe.Unbounded.pop_all_now message_queue in
      List.iter wakeup messages ;
      Lwt_pipe.Unbounded.close message_queue
    in
    match w.buffer with
    | Queue_buffer message_queue -> close_unbounded_queue message_queue
    | Bounded_buffer message_queue -> close_queue message_queue
    | Dropbox_buffer message_box ->
        (try Option.iter wakeup (Lwt_dropbox.peek message_box)
         with Lwt_dropbox.Closed -> ()) ;
        Lwt_dropbox.close message_box

  let pop (type a) (w : a t) =
    let pop_queue message_queue =
      match w.timeout with
      | None -> Lwt_pipe.Bounded.pop message_queue
      | Some timeout ->
          Lwt_pipe.Bounded.pop_with_timeout
            (Systime_os.sleep timeout)
            message_queue
    in
    let pop_unbounded_queue message_queue =
      match w.timeout with
      | None -> Lwt_pipe.Unbounded.pop message_queue
      | Some timeout ->
          Lwt_pipe.Unbounded.pop_with_timeout
            (Systime_os.sleep timeout)
            message_queue
    in
    match w.buffer with
    | Queue_buffer message_queue -> pop_unbounded_queue message_queue
    | Bounded_buffer message_queue -> pop_queue message_queue
    | Dropbox_buffer message_box -> (
        match w.timeout with
        | None ->
            let m = Lwt_dropbox.take message_box in
            Some m
        | Some timeout ->
            Lwt_dropbox.take_with_timeout (Systime_os.sleep timeout) message_box
        )

  (* exception Shutdown *)

  let trigger_shutdown w =
    match w.status with
    | Launching t | Running t -> w.status <- Closing (t, Time.System.now ())
    | _ -> ()
  (*Eio.Switch.(fst w.canceler)*)

  let canceler {canceler; _} = snd canceler

  module type HANDLERS = sig
    type self

    type launch_error

    val on_launch :
      self ->
      Name.t ->
      Types.parameters ->
      (Types.state, launch_error) result Legacy.t

    val on_request :
      self ->
      ('a, 'request_error) Request.t ->
      ('a, 'request_error) result Legacy.t

    val on_no_request : self -> unit Legacy.t

    val on_close : self -> unit Legacy.t

    val on_error :
      self ->
      Worker_types.request_status ->
      ('a, 'request_error) Request.t ->
      'request_error ->
      unit tzresult Legacy.t

    val on_completion :
      self ->
      ('a, 'request_error) Request.t ->
      'a ->
      Worker_types.request_status ->
      unit Legacy.t
  end

  let create_table buffer_kind =
    {buffer_kind; last_id = 0; instances = Nametbl.create ~random:true 10}

  exception Cancel

  let close (type kind) handlers (w : kind t) errs =
    (* FIXME: https://gitlab.com/tezos/tezos/-/issues/3264
              close should be called only once in a worker lifetime *)
    let (module Handlers : HANDLERS with type self = kind t) = handlers in
    let open Lwt_syntax in
    match w.status with
    (* Launching is not accessible from here, as the only occurrence
       in form [launch] and happens before the call to [worker_loop] *)
    | Closed _ | Closing _ | Launching _ -> return_unit
    | Running t0 ->
        w.status <- Closing (t0, Time.System.now ()) ;
        close w ;
        (* let () = Eio.Cancel.cancel (fst w.canceler) Cancel in *)
        w.status <- Closed (t0, Time.System.now (), errs) ;
        let () = Lwt_eio.Promise.await_lwt @@ Handlers.on_close w in
        Nametbl.remove w.table.instances w.name ;
        w.state <- None ;
        return_unit

  let worker_loop (type kind) handlers (w : kind t) =
    let (module Handlers : HANDLERS with type self = kind t) = handlers in
    let open Lwt_syntax in
    Eio.traceln "worker_loop\n%!" ;
    let n_request = ref 0 in
    let rec loop () =
      Eio.traceln "loop %d \n%!" !n_request ;
      match w.status with
      | Closing (_, _) -> ()
      | _ -> (
          (* The call to [protect] here allows the call to [pop] (responsible
             for fetching the next request) to be canceled by the use of the
             [canceler].

             These cancellations cannot affect the processing of ongoing requests.
             This is due to the limited scope of the argument of [protect]. As a
             result, ongoing requests are never canceled by this mechanism.

             In the case when the [canceler] is canceled whilst a request is being
             processed, the processing eventually resolves, at which point a
             recursive call to this [loop] at which point this call to [protect]
             fails immediately with [Canceled]. *)
          let popped =
            Ok ((* Error_monad.protect_result (fun () -> *) pop w (* ) *))
          in
          (* Eio.traceln "popped\n%!" ; *)
          match popped with
          | Error exn -> raise exn
          | Ok None ->
              let () = Lwt_eio.run_lwt @@ fun () -> Handlers.on_no_request w in
              Eio.Fiber.yield () ;
              loop ()
          | Ok (Some (pushed, Message (request, u))) -> (
              n_request := !n_request + 1 ;
              Eio.traceln "request\n%!" ;
              let current_request = Request.view request in
              let treated = Time.System.now () in
              w.current_request <- Some (pushed, treated, current_request) ;
              let r =
                match u with
                | None -> (
                    Eio.traceln "on_request%!" ;
                    let open Lwt_result_syntax in
                    let res =
                      Lwt_eio.Promise.await_lwt @@ Handlers.on_request w request
                    in
                    match res with
                    | Error err -> Lwt.return_error err
                    | Ok res ->
                        let completed = Time.System.now () in
                        w.current_request <- None ;
                        let status =
                          Worker_types.{pushed; treated; completed}
                        in
                        let () =
                          Lwt_eio.Promise.await_lwt
                          @@ Handlers.on_completion w request res status
                        in
                        let*! () =
                          Worker_events.(emit request_no_errors)
                            (current_request, status)
                        in
                        return_unit)
                | Some u -> (
                    (* [res] is a result. But the side effect [wakeup]
                       needs to happen regardless of success (Ok) or failure
                       (Error). To that end, we treat it locally like a regular
                       promise (which happens to carry a [result]) within the Lwt
                       monad. *)
                    Eio.traceln "on_request*************\n%!" ;
                    assert (1 = 2) ;
                    let* res = Handlers.on_request w request in
                    match res with
                    | Error err ->
                        Lwt.wakeup_later u (Error (Request_error err)) ;
                        Lwt.return (Error err)
                    | Ok res ->
                        Eio.traceln "on_request success\n%!" ;
                        Lwt.wakeup_later u (Ok res) ;

                        let completed = Time.System.now () in
                        let status =
                          Worker_types.{pushed; treated; completed}
                        in
                        w.current_request <- None ;
                        let () =
                          Lwt_eio.Promise.await_lwt
                          @@ Handlers.on_completion w request res status
                        in
                        let () =
                          Lwt_eio.Promise.await_lwt
                          @@ Worker_events.(emit request_no_errors)
                               (current_request, status)
                        in
                        Lwt.return (Ok ()))
              in
              match r with
              | Ok () -> loop ()
              | Error err -> (
                  let* r =
                    match w.current_request with
                    | Some (pushed, treated, _request_view) ->
                        let completed = Time.System.now () in
                        w.current_request <- None ;
                        Handlers.on_error
                          w
                          Worker_types.{pushed; treated; completed}
                          request
                          err
                    | None -> assert false
                  in
                  match r with
                  | Ok () -> loop ()
                  | Error errs ->
                      (* let* () = Worker_events.(emit crashed) errs in *)
                      close handlers w (Some errs))))
    in
    let r = Eio.Fiber.fork_promise ~sw:(fst w.canceler) (fun () -> loop ()) in

    try Eio.Promise.await_exn r with
    (* let r = *)
    (*   Error_monad.protect_result ~canceler:w.canceler (fun () -> loop ()) *)
    (* in *)
    | Legacy.Canceled | Lwt_pipe.Closed | Lwt_dropbox.Closed ->
        (* let () = *)
        (*   Lwt_eio.run_lwt (fun () -> Worker_events.(emit terminated) ()) *)
        (* in *)
        close handlers w None
    | exn ->
        (* let* () = Worker_events.(emit crashed) [Exn exn] in *)
        raise exn

  let launch :
      type kind launch_error.
      kind table ->
      ?timeout:Time.System.Span.t ->
      Name.t ->
      Types.parameters ->
      (module HANDLERS
         with type self = kind t
          and type launch_error = launch_error) ->
      (kind t, launch_error) result Legacy.t =
   fun table ?timeout name parameters (module Handlers) ->
    Eio.Switch.run @@ fun sw ->
    let name_s = Format.asprintf "%a" Name.pp name in
    let full_name =
      if name_s = "" then base_name
      else Format.asprintf "%s_%s" base_name name_s
    in
    if Nametbl.mem table.instances name then
      invalid_arg
        (Format.asprintf "Worker.launch: duplicate worker %s" full_name)
    else
      let id =
        table.last_id <- table.last_id + 1 ;
        table.last_id
      in
      let id_name =
        if name_s = "" then base_name else Format.asprintf "%s_%d" base_name id
      in
      let () = Eio.traceln "1 Launching worker %s\n%!" id_name in
      let p =
        Eio.Fiber.fork_promise ~sw (fun () ->
            let () = Eio.traceln "2 Launching worker %s\n%!" id_name in
            let canceler = (sw, Lwt_canceler.create ()) in
            let buffer : kind buffer =
              match table.buffer_kind with
              | Queue -> Queue_buffer (Lwt_pipe.Unbounded.create ())
              | Bounded {size} ->
                  Bounded_buffer
                    (Lwt_pipe.Bounded.create
                       ~max_size:size
                       ~compute_size:(fun _ -> 1)
                       ())
              | Dropbox _ -> Dropbox_buffer (Lwt_dropbox.create ())
            in
            let w =
              {
                parameters;
                name;
                canceler;
                table;
                buffer;
                state = None;
                id;
                worker = Eio.Fiber.fork_promise ~sw (fun () -> ());
                timeout;
                current_request = None;
                status = Launching (Time.System.now ());
              }
            in
            Eio.traceln "3 Launching worker %s\n%!" id_name ;
            Nametbl.add table.instances name w ;
            let () =
              Lwt_eio.Promise.await_lwt
              @@
              if id_name = base_name then Worker_events.(emit started) ()
              else Worker_events.(emit started_for) name_s
            in
            let state =
              Lwt_eio.Promise.await_lwt @@ Handlers.on_launch w name parameters
            in
            let () = Eio.traceln "4 Launching worker %s\n%!" id_name in
            match state with
            | Error err ->
                let () = Eio.traceln "Error launching worker %s\n%!" id_name in

                let () = Nametbl.remove table.instances name in
                let () = Eio.traceln "Error launching worker %s\n%!" id_name in
                Error err
            | Ok state ->
                w.status <- Running (Time.System.now ()) ;
                w.state <- Some state ;
                Eio.traceln "5 Launching worker %s---\n%!" id_name ;
                w.worker <-
                  Lwt_utils.worker
                    ~sw
                    full_name
                    ~on_event:Internal_event.Lwt_worker_logger.on_event
                    ~run:(fun () ->
                      Eio.traceln "Starting run callback" ;
                      try
                        Eio.traceln "Running worker %s%!" full_name ;
                        worker_loop (module Handlers) w
                      with exn ->
                        Eio.traceln
                          "Worker %s failed: %s%!"
                          full_name
                          (Printexc.to_string exn) ;
                        raise exn)
                    ~cancel:(fun () -> Eio.Switch.fail sw Cancel) ;
                Eio.traceln "6 Launching worker %s\n%!" id_name ;
                let r = Ok w in
                Eio.traceln "7 Launching worker %s\n%!" id_name ;
                r)
      in
      Eio.traceln "7 Launching worker %s\n%!" id_name ;
      let p = Lwt_eio.run_eio (fun () -> Eio.Promise.await_exn p) in
      Eio.traceln "8 Launching worker %s\n%!" id_name ;

      p
  (* Lwt_eio.Promise.await_eio_result p *)

  let shutdown w =
    (* The actual cancellation ([Lwt_canceler.cancel w.canceler]) resolves
       immediately because no hooks are registered on the canceler. However, the
       worker ([w.worker]) resolves only once the ongoing request has resolved
       (if any) and some clean-up operations have completed. *)
    let () =
      Lwt_eio.Promise.await_lwt @@ Worker_events.(emit triggering_shutdown) ()
    in
    (* let () = Eio.(fst w.canceler) Cancel in *)
    (match w.status with
    | Launching t | Running t -> w.status <- Closing (t, Time.System.now ())
    | _ -> ()) ;
    Lwt_eio.Promise.await_eio_result @@ w.worker

  let state w =
    match (w.state, w.status) with
    | None, Launching _ ->
        invalid_arg
          (Format.asprintf
             "Worker.state (%s[%a]): state called before worker was initialized"
             base_name
             Name.pp
             w.name)
    | None, (Closing _ | Closed _) ->
        invalid_arg
          (Format.asprintf
             "Worker.state (%s[%a]): state called after worker was terminated"
             base_name
             Name.pp
             w.name)
    | None, _ -> assert false
    | Some state, _ -> state

  let with_state :
      _ t ->
      (Types.state -> (unit, 'b) result Legacy.t) ->
      (unit, 'b) result Legacy.t =
   fun w f ->
    match w.state with
    | Some state -> f state
    | None -> Lwt_eio.Promise.await_eio @@ Eio.Promise.create_resolved (Ok ())

  let pending_requests q = Queue.pending_requests q

  let status {status; _} = status

  let current_request {current_request; _} = current_request

  let information (type a) (w : a t) =
    {
      Worker_types.instances_number = Nametbl.length w.table.instances;
      wstatus = w.status;
      queue_length =
        (match w.buffer with
        | Queue_buffer pipe -> Lwt_pipe.Unbounded.length pipe
        | Bounded_buffer pipe -> Lwt_pipe.Bounded.length pipe
        | Dropbox_buffer _ -> 1);
    }

  let list {instances; _} =
    Nametbl.fold (fun n w acc -> (n, w) :: acc) instances []

  let find_opt {instances; _} = Nametbl.find instances

  let () =
    Internal_event.register_section
      (Internal_event.Section.make_sanitized Name.base)
end

module MakeGroup (Name : Worker_intf.NAME) (Request : Worker_intf.REQUEST) =
struct
  module Events =
    Worker_events.Make (Name) (Request)
      (struct
        type t = tztrace

        let encoding = Error_monad.trace_encoding

        let pp = Error_monad.pp_print_trace
      end)

  module MakeWorker (Types : Worker_intf.TYPES) = struct
    include Make_internal (Name) (Request) (Types) (Events)
  end
end

module MakeSingle
    (Name : Worker_intf.NAME)
    (Request : Worker_intf.REQUEST)
    (Types : Worker_intf.TYPES) =
struct
  module WG = MakeGroup (Name) (Request)
  include WG.MakeWorker (Types)
end
