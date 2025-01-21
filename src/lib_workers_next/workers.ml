module Eio = struct
  include Eio

  module type MutexS = sig
    type t = Mutex.t

    exception Poisoned of exn

    val create : unit -> t

    val with_lock_rw : protect:bool -> t -> (unit -> 'a) -> 'a

    val with_lock_ro : t -> (unit -> 'a) -> 'a
  end

  module Mutex : MutexS = struct
    include Mutex

    let with_lock_rw = use_rw

    let with_lock_ro = use_ro
  end
end

module Farm = struct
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

  let init ~env ~sw () =
    Eio.traceln "Initializing farm" ;
    match !farm_singleton with
    | None ->
        let farm =
          {workers = String.Hashtbl.create 64; env; main_switch = sw}
        in
        farm_singleton := Some farm ;
        farm
    | Some farm -> (*TODO: event warning| failure *) farm

  let _shutdown_worker worker_name =
    Eio.traceln "Shutting down worker %s" worker_name ;
    match !farm_singleton with
    | None ->
        Format.eprintf "Farm not initialized" ;
        assert false
    | Some t -> String.Hashtbl.remove t.workers worker_name

  let launch_worker (type worker) (worker : worker) worker_name domains
      worker_loop =
    match !farm_singleton with
    | None ->
        Format.eprintf "Farm not initialized" ;
        assert false
    | Some t ->
        Eio.traceln "Launching worker %s in the global farm" worker_name ;
        for i = 1 to domains do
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
        Format.eprintf "Farm not initialized" ;
        assert false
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

  (** The following interface are common elements of multiple modules below.
      They are used to minimize repetition. *)
  module type BOX = sig
    (** With [BOX]es, you can put a request right at the front *)
    type t

    (** [put_request worker request] sends the [request] to the [worker]. If the
        [worker] dropbox is closed, then it is a no-op. *)
    val put_request : t -> ('a, 'request_error) Request.t -> unit

    (** [put_request_and_wait worker request] sends the [request] to the
        [worker] and waits for its completion. If the worker dropbox is closed,
        then it returns [Error Closed]. *)
    val put_request_and_wait :
      t ->
      ('a, 'request_error) Request.t ->
      ('a, 'request_error message_error) result Lwt.t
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

    (** [push_request worker request] sends the [request] to the [worker]. The
        promise returned is [true] if the request was pushed successfuly or
        [false] if the worker queue is closed. If the buffer is a bounded queue
        and the underlying queue is full, the call is blocking. *)
    val push_request : 'q t -> ('a, 'request_error) Request.t -> bool Lwt.t

    val push_request_eio : 'q t -> ('a, 'request_error) Request.t -> bool Lwt.t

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

module Worker
    (Name : Worker_intf.NAME)
    (Request : Worker_intf.REQUEST)
    (Types : Worker_intf.TYPES) =
struct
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
      Lwt_eio.run_lwt @@ fun () -> H.on_launch self name params

    let on_close self = Lwt_eio.run_lwt @@ fun () -> H.on_close self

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
  type any_request = Any_request : _ Request.t -> any_request

  type message =
    | Message : {
        request : ('a, 'request_error) Request.t;
        resolver :
          ('a, 'request_error message_error) Result.t Eio.Promise.u option;
        timestamp : Time.System.t;
      }
        -> message
    | Shutdown : message

  type status = Running | Shutdown

  type _ buffer =
    | Queue_buffer : message Eio.Stream.t -> infinite queue buffer
    | Bounded_buffer : message Eio.Stream.t -> bounded queue buffer
    | Dropbox_buffer : message Eio.Stream.t -> dropbox buffer

  and 'kind t = {
    mutex : Eio.Mutex.t;
    timeout : Time.System.Span.t option;
    parameters : Types.parameters;
    buffer : 'kind buffer;
    stream_explorer : int ref;
    mutable state : Types.state option;
    mutable status : status;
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

  and 'kind table = {buffer_kind : 'kind buffer_kind}
  (* let set_state w state = *)
  (*   Eio.Mutex.use_rw ~protect:false w.mutex @@ fun () -> w.state <- state *)

  (* (\* let set_status w status = *\) *)
  (* (\*   Eio.Mutex.use_rw ~protect:false w.mutex @@ fun () -> w.status <- status *\) *)

  (* let get_state w = Eio.Mutex.use_ro w.mutex @@ fun () -> w.state *)

  (* let get_status w = Eio.Mutex.use_ro w.mutex @@ fun () -> w.status *)

  let take (type a) (t : a t) =
    match t.buffer with
    | Queue_buffer q -> Eio.Stream.take q
    | Bounded_buffer q -> Eio.Stream.take q
    | Dropbox_buffer q -> Eio.Stream.take q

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

  let state w = w.state

  let worker_loop (type kind) handlers i (worker : kind t) : [`Stop_daemon] =
    let (module Handlers : EIO_HANDLERS with type self = kind t) = handlers in
    (* Eio.traceln "Worker %a: daemon %d started@." Name.pp worker.name i ; *)
    let rec loop () : [`Stop_daemon] =
      let loop () = loop () in
      match worker.status with
      | Shutdown -> `Stop_daemon
      | Running -> (
          let popped = take_nonblocking worker in
          match popped with
          | None ->
              (* Eio.traceln *)
              (*   "Worker %a: daemon %d no request@." *)
              (*   Name.pp *)
              (*   worker.name *)
              (*   i ; *)
              Handlers.on_no_request worker ;
              loop ()
          | Some (Message {request; resolver; timestamp = pushed}) -> (
              (* Eio.traceln "Worker %a: daemon %d request@." Name.pp worker.name i ; *)
              decr worker.stream_explorer ;
              let treated = Time.System.now () in
              Option.iter
                (fun x ->
                  Eio.traceln
                    "Worker :%a daemon %d error: %a@."
                    Name.pp
                    worker.name
                    i
                    pp
                    (error_of_exn x) ;
                  resolve_error resolver (Any x))
                (Farm.get_error (Format.asprintf "%a" Name.pp worker.name)) ;

              match Handlers.on_request worker request with
              | Ok v ->
                  let completed = Time.System.now () in
                  resolve resolver (Ok v) ;
                  let status = Worker_types.{pushed; treated; completed} in
                  Handlers.on_completion worker request v status ;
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
              | Shutdown -> `Stop_daemon
              | Running ->
                  (* Eio.traceln *)
                  (*   "Worker %a: daemon : %i  shutdown@." *)
                  (*   Name.pp *)
                  (*   worker.name *)
                  (*   i ; *)
                  worker.status <- Shutdown ;
                  Handlers.on_close worker ;
                  (* Add [Shutdown] again to the worker queue to make sure that
                     other daemons see the shutdown request *)
                  add worker Shutdown ;
                  `Stop_daemon))
      (* ) *)
    in
    loop ()

  let create_table buffer_kind = {buffer_kind}

  (** Creates a worker and immediately start its loop on [domains]
      domain_manager *)
  let launch (type kind launch_error) (table : kind table) ?timeout
      ?(domains = 1) ~name parameters handlers : (kind t, launch_error) result =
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
        stream_explorer = ref 0;
        state = None;
        status = Running;
        table;
      }
    in
    let state = Handlers.on_launch worker name parameters in
    match state with
    | Ok state ->
        worker.state <- Some state ;
        Farm.launch_worker
          worker
          (Format.asprintf "%a" Name.pp name)
          domains
          (worker_loop (module Handlers)) ;
        (* for i = 1 to domains do *)
        (*   (\*  *\) *)
        (*   Eio.Fiber.fork_daemon ~sw:worker.switch (fun () -> *)
        (*       let r = *)
        (*         Eio.Domain_manager.run worker.domain_mgr (fun () -> *)
        (*             worker_loop i (module Handlers) worker) *)
        (*       in *)
        (*       (\* Eio.traceln "Worker %a: daemon %d stopped@." Name.pp name i ; *\) *)
        (*       r) *)
        (* done ; *)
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
        stream_explorer = ref 0;
        state = None;
        status = Running;
        table;
        buffer;
      }
    in
    let state = Handlers.on_launch worker name parameters in
    match state with
    | Ok state ->
        worker.state <- Some state ;
        Farm.launch_worker
          worker
          (Format.asprintf "%a" Name.pp name)
          domains
          (worker_loop (module Handlers)) ;

        (* for i = 1 to domains do *)
        (*   (\*  *\) *)

        (*   Eio.Fiber.fork_daemon ~sw:worker.switch (fun () -> *)
        (*       let r = *)
        (*         Eio.Domain_manager.run worker.domain_mgr (fun () -> *)
        (*             worker_loop (module Handlers) i worker) *)
        (*       in *)
        (*       (\* Eio.traceln "Worker %a: daemon %d stopped@." Name.pp name i ; *\) *)
        (*       r) *)
        (* done ; *)
        Ok worker
    | Error e -> Error e

  let push_request_and_wait ~label ?(_priority = 0) worker request =
    match worker.status with
    | Shutdown ->
        let reset = Pretty_printing.add_ansi_marking Format.err_formatter in
        Format.eprintf
          "@{<fg_yellow>Trying to push a request to a shut down worker@}@." ;
        reset () ;
        Eio.Promise.create_resolved (Error (Closed None))
    | Running ->
        let promise, resolver = Eio.Promise.create ~label () in
        let timestamp = Time.System.now () in
        let request = Message {request; resolver = Some resolver; timestamp} in
        add worker request ;
        incr worker.stream_explorer ;
        promise

  let push_request_now ~label:_ ?(_priority = 0) (worker : infinite queue t)
      request =
    let (Queue_buffer message_queue) = worker.buffer in
    let timestamp = Time.System.now () in
    let request = Message {request; timestamp; resolver = None} in
    Eio.Stream.add message_queue request ;
    incr worker.stream_explorer

  let push_request ~label:_ ?(_priority = 0) worker request =
    match worker.status with
    | Shutdown ->
        let reset = Pretty_printing.add_ansi_marking Format.err_formatter in
        Format.eprintf
          "@{<fg_yellow>Trying to push a request to a shut down worker@}@." ;
        reset () ;
        false
    | Running ->
        let timestamp = Time.System.now () in
        let request = Message {request; resolver = None; timestamp} in
        add worker request ;
        incr worker.stream_explorer ;
        true

  let drop_request ~label:_ ?(_priority = 0) worker merge message_box request =
    match worker.status with
    | Running -> (
        Eio.Mutex.with_lock_rw ~protect:true worker.mutex @@ fun () ->
        let merge_res =
          match Eio.Stream.take_nonblocking message_box with
          | None -> merge worker (Any_request request) None
          | Some (Message {request; _}) ->
              merge worker (Any_request request) (Some (Any_request request))
          | Some Shutdown ->
              Eio.Stream.add message_box Shutdown ;
              None
        in
        match merge_res with
        | None -> ()
        | Some (Any_request request) ->
            Eio.Stream.add
              message_box
              (Message
                 {request; timestamp = Time.System.now (); resolver = None}))
    | Shutdown -> ()

  let drop_request_and_wait ~label ?(_priority = 0) worker message_box request =
    match worker.status with
    | Running ->
        let promise, resolver = Eio.Promise.create ~label () in
        Eio.Mutex.with_lock_rw ~protect:true worker.mutex @@ fun () ->
        ignore @@ Eio.Stream.take_nonblocking message_box ;
        Eio.Stream.add
          message_box
          (Message
             {request; timestamp = Time.System.now (); resolver = Some resolver}) ;
        promise
    | Shutdown -> Eio.Promise.create_resolved (Error (Closed None))

  let shutdown w =
    match w.status with
    | Shutdown -> ()
    | Running ->
        (* Eio.Mutex.use_ro w.mutex (fun () -> *)
        (* Eio.traceln "Worker %a: shutdown requested@." Name.pp w.name ; *)
        while not @@ is_empty w do
          (* Empty the worker request queue *)
          (* Eio.traceln "Worker %a: emptying queue@." Name.pp w.name ; *)
          ignore @@ take_nonblocking w
        done ;
        w.stream_explorer := 1 ;
        (* Adds a single shutdown request to the worker queue *)
        (* Eio.traceln "Worker %a: adding shutdown@." Name.pp w.name ; *)
        add w Shutdown (* )  *) ;
        Eio.Fiber.yield ()

  (* module Dropbox = struct *)
  (*   let put_request = *)
  (* end *)

  module Queue = struct
    let push_request_eio = push_request

    let push_request ~label ?_priority worker request =
      Lwt_eio.run_eio @@ fun () -> push_request ~label ?_priority worker request

    let push_request_and_wait ~label ?_priority worker request =
      Lwt_eio.run_eio @@ fun () ->
      push_request_and_wait ~label ?_priority worker request

    let push_request_now ~label ?_priority worker request =
      Lwt_eio.run_eio @@ fun () ->
      push_request_now ~label ?_priority worker request

    let pending_requests (type a) (_worker : a queue t) =
      failwith "TODO: Pending requests need the ability to peek"

    let pending_requests_length (type a) (worker : a queue t) =
      !(worker.stream_explorer)
  end

  module Dropbox = struct
    let put_request ~label ?_priority worker request =
      let (Dropbox {merge}) = worker.table.buffer_kind in
      let (Dropbox_buffer message_box) = worker.buffer in
      Lwt_eio.run_eio @@ fun () ->
      drop_request ~label ?_priority worker merge message_box request

    let put_request_and_wait ~label ?_priority worker request =
      let (Dropbox_buffer message_box) = worker.buffer in
      Lwt_eio.run_eio @@ fun () ->
      drop_request_and_wait ~label ?_priority worker message_box request
  end

  (* let push_request_lwt ~label ?(_priority = 0) t fn params = *)
  (*   let promise = push_request ~label t fn params in *)
  (*   Lwt_eio.Promise.await_eio_result promise *)
end
