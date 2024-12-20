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
        Eio.traceln "Launching worker %s" worker_name ;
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

  type 'a message_error =
    | Closed of error list option
    | Request_error of 'a
    | Any of exn

  (** Supported kinds of internal buffers. *)
  type any_request = Any_request : _ Request.t -> any_request

  type message =
    | Message : {
        request : ('a, 'request_error) Request.t;
        resolver : ('a, 'request_error message_error) Result.t Eio.Promise.u;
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
                  Eio.Promise.resolve_error resolver (Any x))
                (Farm.get_error (Format.asprintf "%a" Name.pp worker.name)) ;

              match Handlers.on_request worker request with
              | Ok v ->
                  let completed = Time.System.now () in
                  Eio.Promise.resolve resolver (Ok v) ;
                  let status = Worker_types.{pushed; treated; completed} in
                  Handlers.on_completion worker request v status ;
                  loop ()
              | Error e -> (
                  Eio.Promise.resolve resolver (Error (Request_error e)) ;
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
                  Eio.Promise.resolve resolver (Error (Any e)) ;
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
  let create (type kind launch_error) (table : kind table) ?timeout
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
        (* mutex = Eio.Mutex.create (); *)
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
  let create_eio (type kind launch_error) (table : kind table) ?timeout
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
        (* mutex = Eio.Mutex.create (); *)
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

  let push_request ~label ?(_priority = 0) worker request =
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
        let request = Message {request; resolver; timestamp} in
        add worker request ;
        incr worker.stream_explorer ;
        promise

  let push_request_lwt ~label ?(_priority = 0) worker request =
    match worker.status with
    | Shutdown ->
        let reset = Pretty_printing.add_ansi_marking Format.err_formatter in
        Format.eprintf
          "@{<fg_yellow>Trying to push a request to a shut down worker@}@." ;
        reset () ;
        Lwt.return_error (Closed None)
    | Running ->
        let promise, resolver = Eio.Promise.create ~label () in
        let timestamp = Time.System.now () in
        let request = Message {request; resolver; timestamp} in
        add worker request ;
        incr worker.stream_explorer ;
        Lwt_eio.Promise.await_eio @@ promise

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

  (* let push_request_lwt ~label ?(_priority = 0) t fn params = *)
  (*   let promise = push_request ~label t fn params in *)
  (*   Lwt_eio.Promise.await_eio_result promise *)
end
