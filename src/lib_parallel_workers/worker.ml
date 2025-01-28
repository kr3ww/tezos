(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)
module Eio = struct
  include Eio

  module type MutexS = sig
    type t = Mutex.t

    exception Poisoned of exn

    val create : unit -> t

    val with_lock_rw : protect:bool -> t -> (unit -> 'a) -> 'a

    (* val with_lock_ro : t -> (unit -> 'a) -> 'a *)
  end

  module Mutex : MutexS = struct
    include Mutex

    let with_lock_rw = use_rw

    (* let with_lock_ro = use_ro *)
  end
end

module Farm = struct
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
        let farm =
          {workers = String.Hashtbl.create 64; env; main_switch = sw}
        in
        farm_singleton := Some farm ;
        farm
    | Some farm ->
        ( Lwt_eio.run_lwt_in_main @@ fun () ->
          Events.(emit already_initialized) () ) ;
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
end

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

  type scope

  type metadata = {scope : scope option}

  (** An error returned when waiting for a message pushed to the worker.
      [Closed errs] is returned if the worker is terminated or has crashed. If the
      worker is terminated, [errs] is an empty list.
      [Request_error err] is returned if the request failed with an error. [Any
      exn] is returned if the request failed with an exception. *)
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

  and any_request = Any_request : _ Request.t * metadata -> any_request

  (** Create a table of workers. *)
  val create_table : 'kind buffer_kind -> 'kind table

  (** The callback handlers specific to each worker instance. *)
  module type HANDLERS = sig
    (** Placeholder replaced with {!t} with the right parameters
        provided by the type of buffer chosen at {!launch}.*)
    type self

    (** The type of errors happening when launching an instance of a worker.  *)
    type launch_error

    (** Builds the initial internal state of a worker at launch.
        It is possible to initialize the message queue.
        Of course calling {!state} will fail at that point. *)
    val on_launch :
      self ->
      Name.t ->
      Types.parameters ->
      (Types.state, launch_error) result Lwt.t

    (** The main request processor, i.e. the body of the event loop. *)
    val on_request :
      self ->
      ('a, 'request_error) Request.t ->
      ('a, 'request_error) result Lwt.t

    (** Called when no request has been made before the timeout, if
        the parameter has been passed to {!launch}. *)
    val on_no_request : self -> unit Lwt.t

    (** A function called when terminating a worker. *)
    val on_close : self -> unit Lwt.t

    (** A function called at the end of the worker loop in case of an error. One
        can first log the incoming error. Then, the error can be filtered out by
        returning [return_unit] and the worker execution continues, or the error
        can be propagated through a [tzresult], making the worker crash. *)
    val on_error :
      self ->
      Worker_types.request_status ->
      ('a, 'request_error) Request.t ->
      'request_error ->
      unit tzresult Lwt.t

    (** A function called at the end of the worker loop in case of a
        successful treatment of the current request. *)
    val on_completion :
      self ->
      ('a, 'request_error) Request.t ->
      'a ->
      Worker_types.request_status ->
      unit Lwt.t
  end

  (** Creates a new worker instance.
      Parameter [queue_size] not passed means unlimited queue. *)
  val launch :
    'kind table ->
    ?timeout:Time.System.Span.t ->
    ?domains:int ->
    Name.t ->
    Types.parameters ->
    (module HANDLERS
       with type self = 'kind t
        and type launch_error = 'launch_error) ->
    ('kind t, 'launch_error) result Lwt.t

  (** Triggers a worker termination and waits for its completion.
      Cannot be called from within the handlers.  *)
  val shutdown : _ t -> unit Lwt.t

  val shutdown_eio : _ t -> unit

  (** The following interface are common elements of multiple modules below.
      They are used to minimize repetition. *)
  module type BOX = sig
    (** With [BOX]es, you can put a request right at the front *)
    type t

    (** [put_request worker request] sends the [request] to the [worker]. If the
        [worker] dropbox is closed, then it is a no-op. *)
    val put_request : t -> ('a, 'request_error) Request.t -> unit

    val put_request_eio : t -> ('a, 'request_error) Request.t -> unit

    (** [put_request_and_wait worker request] sends the [request] to the
        [worker] and waits for its completion. If the worker dropbox is closed,
        then it returns [Error Closed]. *)
    val put_request_and_wait :
      t ->
      ('a, 'request_error) Request.t ->
      ('a, 'request_error message_error) result Lwt.t

    val put_request_and_wait_eio :
      t ->
      ('a, 'request_error) Request.t ->
      ('a, 'request_error message_error) result Eio.Promise.t
  end

  module type QUEUE = sig
    (** With [QUEUE]s, you can push requests in the queue *)
    type 'a t

    (** [push_request_and_wait worker request] sends the [request] to the
        [worker] and waits for its completion. If the [worker] queue is closed,
        then it returns [Error Closed]. If the buffer is a bounded queue and the
        underlying queue is full, the call is blocking. *)
    val push_request_and_wait :
      'q t ->
      ('a, 'request_error) Request.t ->
      ('a, 'request_error message_error) result Lwt.t

    val push_request_and_wait_eio :
      'q t ->
      ('a, 'request_error) Request.t ->
      ('a, 'request_error message_error) result Eio.Promise.t

    (** [push_request worker request] sends the [request] to the [worker]. The
        promise returned is [true] if the request was pushed successfuly or
        [false] if the worker queue is closed. If the buffer is a bounded queue
        and the underlying queue is full, the call is blocking. *)
    val push_request : 'q t -> ('a, 'request_error) Request.t -> bool Lwt.t

    val push_request_eio : 'q t -> ('a, 'request_error) Request.t -> bool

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

    val push_request_now_eio :
      infinite queue t -> ('a, 'request_error) Request.t -> unit
  end

  (** Exports the canceler to allow cancellation of other tasks when this
      worker is shutdown or when it dies. *)
  val canceler : _ t -> Lwt_canceler.t

  (** Triggers a worker termination. *)
  val trigger_shutdown : _ t -> unit

  (** Access the internal state, once initialized. *)
  val state : _ t -> Types.state

  (** [with_state w f] calls [f] on the current state of worker [w] if
      it was intialized and not closed or crashed, otherwise
      returns immediately. *)
  val with_state :
    _ t ->
    (Types.state -> (unit, 'request_error) result Lwt.t) ->
    (unit, 'request_error) result Lwt.t

  val with_state_eio :
    _ t ->
    (Types.state -> (unit, 'request_error) result) ->
    (unit, 'request_error) result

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

module Events = struct
  include Internal_event.Simple

  let section = ["worker"]

  let no_request =
    declare_2
      ~section
      ~name:"no_request"
      ~msg:"no request for worker $worker_name ($daemon %d)"
      ~level:Debug
      ("worker_name", Data_encoding.string)
      ("daemon", Data_encoding.int16)
end

module Worker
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

  module type HANDLERS = sig
    type self

    type launch_error

    val on_launch :
      self ->
      Name.t ->
      Types.parameters ->
      (Types.state, launch_error) result Lwt.t

    val on_request :
      self ->
      ('a, 'request_error) Request.t ->
      ('a, 'request_error) result Lwt.t

    val on_no_request : self -> unit Lwt.t

    val on_close : self -> unit Lwt.t

    val on_error :
      self ->
      Worker_types.request_status ->
      ('a, 'request_error) Request.t ->
      'request_error ->
      unit tzresult Lwt.t

    val on_completion :
      self ->
      ('a, 'request_error) Request.t ->
      'a ->
      Worker_types.request_status ->
      unit Lwt.t
  end

  module type EIO_HANDLERS = sig
    type self

    type launch_error

    val on_launch :
      self -> Name.t -> Types.parameters -> (Types.state, launch_error) result

    val on_request :
      self -> ('a, 'request_error) Request.t -> ('a, 'request_error) result

    val on_no_request : self -> unit

    val on_close : self -> unit

    val on_error :
      self ->
      Worker_types.request_status ->
      ('a, 'request_error) Request.t ->
      'request_error ->
      unit tzresult

    val on_completion :
      self ->
      ('a, 'request_error) Request.t ->
      'a ->
      Worker_types.request_status ->
      unit
  end

  module Mk (H : HANDLERS) :
    EIO_HANDLERS with type self = H.self and type launch_error = H.launch_error =
  struct
    type self = H.self

    type launch_error = H.launch_error

    let on_launch self name params =
      Lwt_eio.Promise.await_lwt @@ H.on_launch self name params

    let on_close self = Lwt_eio.run_lwt_in_main @@ fun () -> H.on_close self

    let on_request self request =
      Lwt_eio.run_lwt_in_main @@ fun () -> H.on_request self request

    let on_no_request self =
      Lwt_eio.run_lwt_in_main @@ fun () -> H.on_no_request self

    let on_error self status request error =
      Lwt_eio.run_lwt_in_main @@ fun () -> H.on_error self status request error

    let on_completion self request params status =
      Lwt_eio.run_lwt_in_main @@ fun () ->
      H.on_completion self request params status
  end

  module Nametbl = Hashtbl.MakeSeeded (struct
    type t = Name.t

    (* See [src/lib_base/tzPervasives.ml] for an explanation *)
    [@@@ocaml.warning "-32"]

    let hash = Hashtbl.seeded_hash

    let seeded_hash = Hashtbl.seeded_hash

    [@@@ocaml.warning "+32"]

    let equal = Name.equal
  end)

  type 'a queue

  and bounded

  and infinite

  type dropbox

  type scope

  type metadata = {scope : scope option}

  type 'a message_error =
    | Closed of error list option
    | Request_error of 'a
    | Any of exn

  let resolve_error : ('a, 'b) result Eio.Promise.u option -> 'b -> unit =
   fun resolver error ->
    match resolver with
    | Some resolver -> Eio.Promise.resolve_error resolver error
    | None -> ()

  let resolve : ('a, 'b) result Eio.Promise.u option -> ('a, 'b) result -> unit
      =
   fun resolver res ->
    match resolver with
    | Some resolver -> Eio.Promise.resolve resolver res
    | None -> ()

  (** Supported kinds of internal buffers. *)
  type any_request = Any_request : _ Request.t * metadata -> any_request

  type message =
    | Message : {
        request : ('a, 'request_error) Request.t;
        resolver :
          ('a, 'request_error message_error) Result.t Eio.Promise.u option;
        metadata : metadata;
        timestamp : Time.System.t;
      }
        -> message
    | Shutdown : message

  (* type status = Running | Shutdown *)

  type _ buffer =
    | Queue_buffer : message Eio.Stream.t -> infinite queue buffer
    | Bounded_buffer : message Eio.Stream.t -> bounded queue buffer
    | Dropbox_buffer : message Eio.Stream.t -> dropbox buffer

  and 'kind t = {
    mutex : Eio.Mutex.t;
    timeout : Time.System.Span.t option;
    parameters : Types.parameters;
    buffer : 'kind buffer;
    mutable stream_explorer : (Ptime.t * Request.view) list;
    mutable state : Types.state option;
    mutable status : Worker_types.worker_status;
    mutable current_request :
      (Time.System.t * Time.System.t * Request.view) option;
    canceler : Lwt_canceler.t; (*used for compatibility with Lwt*)
    name : Name.t;
    table : 'kind table;
  }

  and _ buffer_kind =
    | Queue : infinite queue buffer_kind
    | Bounded : {size : int} -> bounded queue buffer_kind
    | Dropbox : {
        merge :
          dropbox t -> any_request -> any_request option -> any_request option;
      }
        -> dropbox buffer_kind

  and 'kind table = {
    buffer_kind : 'kind buffer_kind;
    mutable last_id : int;
    instances : 'kind t Nametbl.t;
  }
  (* let set_state w state = *)
  (*   Eio.Mutex.use_rw ~protect:false w.mutex @@ fun () -> w.state <- state *)

  (* (\* let set_status w status = *\) *)
  (* (\*   Eio.Mutex.use_rw ~protect:false w.mutex @@ fun () -> w.status <- status *\) *)

  (* let get_state w = Eio.Mutex.use_ro w.mutex @@ fun () -> w.state *)

  (* let get_status w = Eio.Mutex.use_ro w.mutex @@ fun () -> w.status *)

  (* let take (type a) (t : a t) = *)
  (*   match t.buffer with *)
  (*   | Queue_buffer q -> Eio.Stream.take q *)
  (*   | Bounded_buffer q -> Eio.Stream.take q *)
  (*   | Dropbox_buffer q -> Eio.Stream.take q *)

  let take_nonblocking (type a) (t : a t) =
    match t.buffer with
    | Queue_buffer q -> Eio.Stream.take_nonblocking q
    | Bounded_buffer q -> Eio.Stream.take_nonblocking q
    | Dropbox_buffer q -> Eio.Stream.take_nonblocking q

  let add (type a) (t : a t) (m : message) =
    match t.buffer with
    | Queue_buffer q -> Eio.Stream.add q m
    | Bounded_buffer q -> Eio.Stream.add q m
    | Dropbox_buffer q -> Eio.Stream.add q m

  (* let add_nonblocking (type a) (t : a t) (m : message) = *)
  (*   Eio.Fiber.fork_promise ~sw:t.switch (fun () -> add t m) *)

  let is_empty (type a) (t : a t) =
    match t.buffer with
    | Queue_buffer q -> Eio.Stream.is_empty q
    | Bounded_buffer q -> Eio.Stream.is_empty q
    | Dropbox_buffer q -> Eio.Stream.is_empty q

  type exn += Request_exn

  let state w =
    match (w.state, w.status) with
    | None, Launching _ ->
        invalid_arg
          (Format.asprintf
             "Worker.state ([%a]): state called before worker was initialized"
             Name.pp
             w.name)
    | None, (Closing _ | Closed _) ->
        invalid_arg
          (Format.asprintf
             "Worker.state ([%a]): state called after worker was terminated"
             Name.pp
             w.name)
    | None, _ -> assert false
    | Some state, _ -> state

  let with_state :
      type a.
      a t ->
      (Types.state -> (unit, 'request_error) result Lwt.t) ->
      (unit, 'request_error) result Lwt.t =
   fun w f ->
    match w.state with None -> Lwt.return (Ok ()) | Some state -> f state

  let with_state_eio :
      type a.
      a t ->
      (Types.state -> (unit, 'request_error) result) ->
      (unit, 'request_error) result =
   fun w f -> match w.state with None -> Ok () | Some state -> f state

  let pending_requests _q = [] (* TODO *)

  let status w = w.status

  let current_request w = w.current_request

  let information (type a) (w : a t) =
    {
      Worker_types.instances_number = Nametbl.length w.table.instances;
      wstatus = w.status;
      queue_length =
        (match w.buffer with
        | Queue_buffer q -> Eio.Stream.length q
        | Bounded_buffer q -> Eio.Stream.length q
        | Dropbox_buffer q -> Eio.Stream.length q);
    }

  let list {instances; _} =
    Nametbl.fold (fun k v acc -> (k, v) :: acc) instances []

  let find_opt {instances; _} name = Nametbl.find_opt instances name

  let worker_loop (type kind) handlers i (worker : kind t) : [`Stop_daemon] =
    let (module Handlers : EIO_HANDLERS with type self = kind t) = handlers in
    let rec loop () : [`Stop_daemon] =
      match worker.status with
      | Launching _ -> assert false
      | Closing _ | Closed _ ->
          add worker Shutdown ;
          `Stop_daemon
      | Running _ -> (
          let popped = take_nonblocking worker in
          match popped with
          | None ->
              let worker_full_name =
                Format.asprintf
                  "%s-%a"
                  (String.concat "/" Name.base)
                  Name.pp
                  worker.name
              in
              Events.emit Events.no_request (worker_full_name, i)
              |> Lwt_eio.Promise.await_lwt ;
              Handlers.on_no_request worker ;
              Eio.Fiber.yield () ;
              loop ()
          | Some (Message {request; metadata = _; resolver; timestamp = pushed})
            -> (
              worker.stream_explorer <-
                List.tl worker.stream_explorer
                |> Stdlib.Option.value ~default:[] ;
              let treated = Time.System.now () in
              Option.iter
                (fun x -> resolve_error resolver (Any x))
                (Farm.get_error (Format.asprintf "%a" Name.pp worker.name)) ;

              match Handlers.on_request worker request with
              | Ok v ->
                  let completed = Time.System.now () in
                  resolve resolver (Ok v) ;
                  let status = Worker_types.{pushed; treated; completed} in
                  Handlers.on_completion worker request v status ;
                  ( Lwt_eio.run_lwt_in_main @@ fun () ->
                    Worker_events.(emit request_no_errors)
                      (Request.view request, status) ) ;
                  loop ()
              | Error e -> (
                  resolve resolver (Error (Request_error e)) ;
                  let r =
                    let status =
                      Worker_types.
                        {pushed; treated; completed = Time.System.now ()}
                    in
                    Handlers.on_error worker status request e
                  in
                  match r with
                  | Ok () -> loop ()
                  | Error _errs ->
                      (* TODO: emit error event *)
                      add worker Shutdown ;
                      `Stop_daemon)
              | exception e ->
                  (* TODO: handle exn case *)
                  resolve resolver (Error (Any e)) ;
                  loop ())
          | Some Shutdown -> (
              (* Eio.Mutex.use_rw ~protect:true worker.mutex (fun () -> *)
              match worker.status with
              | Closing _ | Closed _ ->
                  add worker Shutdown ;
                  `Stop_daemon
              | Launching _ -> assert false
              | Running birth ->
                  worker.status <- Closing (birth, Time.System.now ()) ;
                  Handlers.on_close worker ;
                  (Lwt_eio.run_lwt_in_main @@ Worker_events.(emit terminated)) ;

                  worker.status <- Closed (birth, Time.System.now (), None) ;
                  (* Add [Shutdown] again to the worker queue to make sure that
                     other daemons see the shutdown request *)
                  add worker Shutdown ;
                  `Stop_daemon))
      (* ) *)
    in
    loop ()

  let create_table buffer_kind =
    {buffer_kind; last_id = 0; instances = Nametbl.create ~random:true 10}

  (** Creates a worker and immediately start its loop on [domains]
      domain_manager *)
  let launch (type kind launch_error) (table : kind table) ?timeout
      ?(domains = 1) name parameters handlers :
      (kind t, launch_error) result Lwt.t =
    let (module Lwt_handlers : HANDLERS
          with type self = kind t
           and type launch_error = launch_error) =
      handlers
    in
    ignore timeout ;
    let module Handlers :
      EIO_HANDLERS with type self = kind t and type launch_error = launch_error =
      Mk (Lwt_handlers) in
    let buffer : kind buffer =
      match table.buffer_kind with
      | Queue -> Queue_buffer (Eio.Stream.create max_int)
      | Bounded {size} -> Bounded_buffer (Eio.Stream.create size)
      | Dropbox _ -> Dropbox_buffer (Eio.Stream.create 1)
    in
    let worker =
      {
        mutex = Eio.Mutex.create ();
        timeout = None;
        name;
        parameters;
        buffer;
        canceler = Lwt_canceler.create ();
        stream_explorer = [];
        current_request = None;
        state = None;
        status = Launching (Time.System.now ());
        table;
      }
    in
    Lwt_eio.run_eio @@ fun () ->
    let state = Handlers.on_launch worker name parameters in
    Lwt_eio.Promise.await_lwt
    @@ Worker_events.(emit started_for) (Format.asprintf "%a" Name.pp name) ;
    match state with
    | Ok state ->
        worker.state <- Some state ;
        worker.status <- Worker_types.Running (Time.System.now ()) ;
        Farm.launch_worker
          worker
          (Format.asprintf "%a" Name.pp name)
          domains
          (worker_loop (module Handlers)) ;
        Ok worker
    | Error e -> Error e

  (** Creates a worker and immediately start its loop on [domains]
      domain_manager *)
  let launch_eio (type kind launch_error) (table : kind table) ?timeout
      ?(domains = 1) ~name parameters handlers : (kind t, launch_error) result =
    let (module Handlers : EIO_HANDLERS
          with type self = kind t
           and type launch_error = launch_error) =
      handlers
    in
    ignore timeout ;
    let buffer : kind buffer =
      match table.buffer_kind with
      | Queue -> Queue_buffer (Eio.Stream.create max_int)
      | Bounded {size} -> Bounded_buffer (Eio.Stream.create size)
      | Dropbox _ -> Dropbox_buffer (Eio.Stream.create 1)
    in
    let worker =
      {
        mutex = Eio.Mutex.create ();
        timeout = None;
        name;
        parameters;
        stream_explorer = [];
        canceler = Lwt_canceler.create ();
        state = None;
        status = Launching (Time.System.now ());
        current_request = None;
        table;
        buffer;
      }
    in
    let state = Handlers.on_launch worker name parameters in
    ( Lwt_eio.run_lwt_in_main @@ fun () ->
      Worker_events.(emit started_for) (Format.asprintf "%a" Name.pp name) ) ;

    match state with
    | Ok state ->
        worker.state <- Some state ;
        worker.status <- Worker_types.Running (Time.System.now ()) ;
        Farm.launch_worker
          worker
          (Format.asprintf "%a" Name.pp name)
          domains
          (worker_loop (module Handlers)) ;
        Ok worker
    | Error e -> Error e

  let pp_worker_status ppf =
    let open Worker_types in
    function
    | Running _ -> Format.fprintf ppf "Shutdown"
    | Launching _ -> Format.fprintf ppf "Launching"
    | Closing _ -> Format.fprintf ppf "Closing"
    | Closed _ -> Format.fprintf ppf "Closed"

  let drop_request ?(_priority = 0) worker merge message_box request metadata =
    match worker.status with
    | Running _ -> (
        Eio.Mutex.with_lock_rw ~protect:true worker.mutex @@ fun () ->
        let merge_res =
          match Eio.Stream.take_nonblocking message_box with
          | None -> merge worker (Any_request (request, metadata)) None
          | Some (Message {request = old; metadata = old_metadata; _}) ->
              merge
                worker
                (Any_request (request, metadata))
                (Some (Any_request (old, old_metadata)))
          | Some Shutdown ->
              Eio.Stream.add message_box Shutdown ;
              None
        in
        match merge_res with
        | None -> ()
        | Some (Any_request (request, metadata)) ->
            Eio.Stream.add
              message_box
              (Message
                 {
                   request;
                   metadata;
                   timestamp = Time.System.now ();
                   resolver = None;
                 }))
    | Launching _ | Closing _ | Closed _ -> ()

  let drop_request_and_wait ?(_priority = 0) worker message_box request metadata
      =
    match worker.status with
    | Running _ ->
        let promise, resolver =
          Eio.Promise.create (* shoud we use label? *) ()
        in
        Eio.Mutex.with_lock_rw ~protect:true worker.mutex @@ fun () ->
        ignore @@ Eio.Stream.take_nonblocking message_box ;
        Eio.Stream.add
          message_box
          (Message
             {
               request;
               metadata;
               timestamp = Time.System.now ();
               resolver = Some resolver;
             }) ;
        promise
    | Launching _ | Closing _ | Closed _ ->
        Eio.Promise.create_resolved (Error (Closed None))

  let shutdown_eio w =
    match w.status with
    | Launching _ | Closed _ | Closing _ ->
        add w Shutdown ;
        Eio.Fiber.yield ()
    | Running _ ->
        w.status <- Closing (Time.System.now (), Time.System.now ()) ;
        while not @@ is_empty w do
          ignore @@ take_nonblocking w
        done ;
        w.stream_explorer <- [] ;
        add w Shutdown (* )  *) ;
        Eio.Fiber.yield ()

  let shutdown w = Lwt_eio.run_eio @@ fun () -> shutdown_eio w

  module type BOX = sig
    type t

    val put_request : t -> ('a, 'request_error) Request.t -> unit

    val put_request_eio : t -> ('a, 'request_error) Request.t -> unit

    val put_request_and_wait :
      t ->
      ('a, 'request_error) Request.t ->
      ('a, 'request_error message_error) result Lwt.t

    val put_request_and_wait_eio :
      t ->
      ('a, 'request_error) Request.t ->
      ('a, 'request_error message_error) result Eio.Promise.t
  end

  module type QUEUE = sig
    type 'a t

    val push_request_and_wait :
      'q t ->
      ('a, 'request_error) Request.t ->
      ('a, 'request_error message_error) result Lwt.t

    val push_request_and_wait_eio :
      'q t ->
      ('a, 'request_error) Request.t ->
      ('a, 'request_error message_error) result Eio.Promise.t

    val push_request : 'q t -> ('a, 'request_error) Request.t -> bool Lwt.t

    val push_request_eio : 'q t -> ('a, 'request_error) Request.t -> bool

    val pending_requests : 'a t -> (Time.System.t * Request.view) list

    val pending_requests_length : 'a t -> int
  end

  let make_metadata () =
    (* This pattern is equivalent to:
       ```
       let scope =
         if "ppx is enabled" then
           Opentelemetry.Scope.get_ambient_scope ()
         else
           None
       ```
    *)
    let scope =
      (None
      [@profiler.custom
        {driver_ids = [Opentelemetry]}
          (Opentelemetry.Scope.get_ambient_scope ())])
    in
    {scope}

  module Dropbox = struct
    let put_request_eio worker request =
      let (Dropbox {merge}) = worker.table.buffer_kind in
      let (Dropbox_buffer message_box) = worker.buffer in
      let metadata = make_metadata () in
      drop_request worker merge message_box request metadata

    let put_request worker request = put_request_eio worker request

    let put_request_and_wait_eio worker request =
      let (Dropbox_buffer message_box) = worker.buffer in
      let metadata = make_metadata () in
      drop_request_and_wait worker message_box request metadata

    let put_request_and_wait worker request =
      let (Dropbox_buffer message_box) = worker.buffer in
      let metadata = make_metadata () in
      Lwt_eio.Promise.await_eio
      @@ drop_request_and_wait worker message_box request metadata
  end

  module Queue = struct
    let push_request ?(_priority = 0) worker request metadata =
      match worker.status with
      | Closing _ | Closed _ | Launching _ ->
          let reset = Pretty_printing.add_ansi_marking Format.err_formatter in
          Format.eprintf
            "@{<fg_yellow>Worker %a state (%a) does not allow it to handle \
             requests@}@."
            Name.pp
            worker.name
            pp_worker_status
            worker.status ;
          reset () ;
          false
      | Running _ ->
          let timestamp = Time.System.now () in
          let message =
            Message {request; metadata; resolver = None; timestamp}
          in
          add worker message ;
          worker.stream_explorer <-
            (timestamp, Request.view request) :: worker.stream_explorer ;
          true

    let push_request_now ?(_priority = 0) (worker : infinite queue t) request
        metadata =
      let (Queue_buffer message_queue) = worker.buffer in
      let timestamp = Time.System.now () in
      let message = Message {request; metadata; timestamp; resolver = None} in
      Eio.Stream.add message_queue message ;
      worker.stream_explorer <-
        (timestamp, Request.view request) :: worker.stream_explorer

    let push_request_and_wait ?(_priority = 0) worker request metadata =
      match worker.status with
      | Closing _ | Closed _ | Launching _ ->
          let reset = Pretty_printing.add_ansi_marking Format.err_formatter in
          Format.eprintf
            "@{<fg_yellow>Worker %a state (%a) does not allow it to handle \
             requests@}@."
            Name.pp
            worker.name
            pp_worker_status
            worker.status ;
          reset () ;
          Eio.Promise.create_resolved (Error (Closed None))
      | Running _ ->
          let promise, resolver =
            Eio.Promise.create (* should we use ~label?*) ()
          in
          let timestamp = Time.System.now () in
          let message =
            Message {request; metadata; resolver = Some resolver; timestamp}
          in
          add worker message ;
          worker.stream_explorer <-
            (timestamp, Request.view request) :: worker.stream_explorer ;
          promise

    let push_request_eio worker request =
      let metadata = make_metadata () in
      push_request worker request metadata

    let push_request worker request =
      let metadata = make_metadata () in
      Lwt_eio.run_eio @@ fun () -> push_request worker request metadata

    let push_request_and_wait_eio worker request =
      let metadata = make_metadata () in
      push_request_and_wait worker request metadata

    let push_request_and_wait worker request =
      let metadata = make_metadata () in
      Lwt_eio.Promise.await_eio @@ push_request_and_wait worker request metadata

    let push_request_now_eio worker request =
      let metadata = make_metadata () in
      push_request_now worker request metadata

    let push_request_now worker request =
      let metadata = make_metadata () in
      push_request_now worker request metadata

    let pending_requests (type a) (worker : a queue t) = worker.stream_explorer

    let pending_requests_length (type a) (worker : a queue t) =
      List.length worker.stream_explorer
  end

  let trigger_shutdown (type a) (w : a t) =
    match w.status with
    | Launching birth | Running birth | Closing (birth, _) | Closed (birth, _, _)
      ->
        (match w.buffer with
        | Queue_buffer message_queue -> Eio.Stream.add message_queue Shutdown
        | Bounded_buffer message_queue -> Eio.Stream.add message_queue Shutdown
        | Dropbox_buffer message_queue -> Eio.Stream.add message_queue Shutdown) ;
        w.status <- Closing (birth, Time.System.now ())

  let canceler {canceler; _} = canceler

  (* let push_request_lwt ~label ?(_priority = 0) t fn params = *)
  (*   let promise = push_request ~label t fn params in *)
  (*   Lwt_eio.Promise.await_eio_result promise *)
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
    include Worker (Name) (Request) (Types) (Events)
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
