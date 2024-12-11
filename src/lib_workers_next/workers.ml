type t = {mutable state : string; mutable run : (unit -> unit) option}

let workers : t list ref = ref []

let init () = {state = ""; run = None}

let register t = workers := t :: !workers

let update t v run =
  t.state <- v ;
  t.run <- run

let create clock env t =
  Eio.Domain_manager.run env (fun () ->
      let i = ref 0 in
      while true do
        Eio.traceln "%s: %d" t.state !i ;
        incr i ;
        Eio.Time.sleep clock 1. ;
        match t.run with
        | Some r ->
            Eio.Domain_manager.run env r ;
            t.run <- None
        | None -> ()
      done
      |> ignore)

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
      (Types.state, launch_error) result Eio.Promise.t

    val on_request : self -> ('a, 'request_error) Request.t -> unit -> 'a

    val on_no_request : self -> unit Eio.Promise.t

    val on_close : self -> unit Eio.Promise.t

    val on_error :
      self ->
      Worker_types.request_status ->
      ('a, 'request_error) Request.t ->
      'request_error ->
      unit tzresult Eio.Promise.t

    val on_completion :
      self ->
      ('a, 'request_error) Request.t ->
      'a ->
      Worker_types.request_status ->
      unit Eio.Promise.t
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
        request : ('a, 'b) Request.t;
        resolver : ('a, exn) Result.t Eio.Promise.u;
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
    (* EIO Stuff *)
    switch : Eio.Switch.t;
    domain_mgr : [`Domain_mgr] Eio.Domain_manager.t;
  }

  and _ buffer_kind =
    | Queue : infinite queue buffer_kind
    | Bounded : {size : int} -> bounded queue buffer_kind
    | Dropbox : {
        merge :
          dropbox t -> any_request -> any_request option -> any_request option;
      }
        -> dropbox buffer_kind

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

  let is_empty (type a) (t : a t) =
    match t.buffer with
    | Queue_buffer q -> Eio.Stream.is_empty q
    | Bounded_buffer q -> Eio.Stream.is_empty q
    | Dropbox_buffer q -> Eio.Stream.is_empty q

  type exn += Request_exn

  let state w = w.state

  let switch w = w.switch

  let worker_loop (type kind) i handlers (w : kind t) : [`Stop_daemon] =
    let (module Handlers : HANDLERS with type self = kind t) = handlers in
    Eio.Switch.run ~name:(Printf.sprintf "switch: run worker %d" i)
    @@ fun _switch ->
    let rec loop () : [`Stop_daemon] =
      let popped = take w in
      let treated = Time.System.now () in
      match popped with
      | Message {request; resolver; timestamp = pushed} -> (
          decr w.stream_explorer ;
          let r =
            let res = Ok (Handlers.on_request w request ()) in
            match res with
            | Ok v ->
                let completed = Time.System.now () in
                Eio.Promise.resolve resolver (Ok v) ;
                let status = Worker_types.{pushed; treated; completed} in
                Eio.Promise.await (Handlers.on_completion w request v status) ;
                Ok v
            | Error e ->
                Eio.Promise.resolve resolver (Error Request_exn) ;
                Error e
          in
          match r with
          | Ok _ -> loop ()
          | Error e -> (
              let r =
                let status =
                  Worker_types.{pushed; treated; completed = Time.System.now ()}
                in
                Eio.Promise.await (Handlers.on_error w status request e)
              in
              match r with
              | Ok () -> loop ()
              | Error _errs -> (* close handlers w (Some errs)  *) assert false)
          )
      | Shutdown ->
          w.status <- Shutdown ;
          (* Add [Shutdown] again to the worker queue to make sure that
             other daemons see the shutdown request *)
          add w Shutdown ;
          `Stop_daemon
    in
    loop ()

  (** Creates a worker and immediately start its loop on [domains]
      domain_manager *)
  let create (type kind launch_error) (kind : kind buffer_kind) ~domains ~name
      parameters ~sw domain_mgr handlers : (kind t, launch_error) result =
    let (module Handlers : HANDLERS
          with type self = kind t
           and type launch_error = launch_error) =
      handlers
    in
    let buffer : kind buffer =
      match kind with
      | Queue -> Queue_buffer (Eio.Stream.create max_int)
      | Bounded {size} -> Bounded_buffer (Eio.Stream.create size)
      | Dropbox _ -> Dropbox_buffer (Eio.Stream.create 1)
    in
    let worker =
      {
        timeout = None;
        name;
        parameters;
        buffer;
        stream_explorer = ref 0;
        switch = sw;
        domain_mgr;
        state = None;
        status = Running;
      }
    in
    let state = Eio.Promise.await (Handlers.on_launch worker name parameters) in
    match state with
    | Ok state ->
        worker.state <- Some state ;
        for i = 1 to domains do
          (*  *)
          Eio.Fiber.fork_daemon ~sw:worker.switch (fun () ->
              Eio.Domain_manager.run worker.domain_mgr (fun () ->
                  worker_loop i (module Handlers) worker))
        done ;
        Ok worker
    | Error e -> Error e

  exception Pushing_to_shutdown_worker of string

  let push_request ~label ?(_priority = 0) w request _params =
    match w.status with
    | Shutdown ->
        let reset = Pretty_printing.add_ansi_marking Format.err_formatter in
        Format.eprintf
          "@{<fg_yellow>Trying to push a request to a shut down worker@}@." ;
        reset () ;
        Eio.Promise.create_resolved (Error (Pushing_to_shutdown_worker label))
    | Running ->
        let promise, resolver = Eio.Promise.create ~label () in
        let timestamp = Time.System.now () in
        let request = Message {request; resolver; timestamp} in
        add w request ;
        incr w.stream_explorer ;
        promise

  let push_request_lwt ~label ?(_priority = 0) w request _params =
    match w.status with
    | Shutdown ->
        let reset = Pretty_printing.add_ansi_marking Format.err_formatter in
        Format.eprintf
          "@{<fg_yellow>Trying to push a request to a shut down worker@}@." ;
        reset () ;
        Lwt_eio.Promise.await_eio_result
        @@ Eio.Promise.create_resolved
             (Error (Pushing_to_shutdown_worker label))
    | Running ->
        let promise, resolver = Eio.Promise.create ~label () in
        let timestamp = Time.System.now () in
        let request = Message {request; resolver; timestamp} in
        add w request ;
        incr w.stream_explorer ;
        Lwt_eio.Promise.await_eio_result @@ promise

  let shutdown w =
    while not @@ is_empty w do
      (* Empty the worker request queue *)
      ignore @@ take_nonblocking w
    done ;
    w.stream_explorer := 1 ;
    (* Adds a single shutdown request to the worker queue *)
    add w Shutdown

  (* let push_request_lwt ~label ?(_priority = 0) t fn params = *)
  (*   let promise = push_request ~label t fn params in *)
  (*   Lwt_eio.Promise.await_eio_result promise *)
end
