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

module Neo = struct
  type request =
    | Request : {
        fn : 'a -> 'b;
        params : 'a;
        resolver : ('b, exn) Result.t Eio.Promise.u;
        priority : int;
      }
        -> request
    | Shutdown : request

  type state = Running | Shutdown

  type t = {
    (* domain_pool : 'a Eio.Promise.t list; *)
    stream : request Eio.Stream.t;
    stream_explorer : int ref;
    switch : Eio.Switch.t;
    domain_mgr : [`Domain_mgr] Eio.Domain_manager.t;
    mutable state : state;
  }

  let created = ref None

  let worker_loop i t =
    Eio.Switch.run ~name:(Printf.sprintf "switch: run worker %d" i)
    @@ fun switch ->
    let rec loop () =
      match Eio.Stream.take t.stream with
      | Request {fn; resolver; params; _} ->
          decr t.stream_explorer ;
          Eio.Fiber.fork ~sw:switch (fun () ->
              Eio.Promise.resolve
                resolver
                (try Ok (fn params) with ex -> Error ex)) ;
          Eio.Fiber.yield () ;
          loop ()
      | Shutdown ->
          t.state <- Shutdown ;
          created := None ;
          (* Add [Shutdown] again to the worker queue to make sure that
             other daemons see the shutdown request *)
          Eio.Stream.add t.stream Shutdown ;
          `Stop_daemon
    in
    loop ()

  (** Creates a worker and immediately start its loop on [domains]
      domain_manager *)
  let create ~domains switch domain_mgr =
    match !created with
    | Some worker ->
        let reset = Pretty_printing.add_ansi_marking Format.err_formatter in
        Format.eprintf
          "@{<fg_yellow>The worker is unique and rules them all, I'm just \
           returning the one that was already created@}@." ;
        reset () ;
        worker
    | None ->
        let worker =
          {
            stream = Eio.Stream.create max_int;
            stream_explorer = ref 0;
            switch;
            domain_mgr;
            state = Running;
          }
        in
        created := Some worker ;
        for i = 1 to domains do
          (*  *)
          Eio.Fiber.fork_daemon ~sw:worker.switch (fun () ->
              Eio.Domain_manager.run worker.domain_mgr (fun () ->
                  worker_loop i worker))
        done ;
        worker

  exception Pushing_to_shutdown_worker of string

  let push_request ~label ?(priority = 0) t fn params =
    match t.state with
    | Shutdown ->
        let reset = Pretty_printing.add_ansi_marking Format.err_formatter in
        Format.eprintf
          "@{<fg_yellow>Trying to push a request to a shut down worker@}@." ;
        reset () ;
        Eio.Promise.create_resolved (Error (Pushing_to_shutdown_worker label))
    | Running ->
        let promise, resolver = Eio.Promise.create ~label () in
        let request = Request {fn; resolver; priority; params} in
        Eio.Stream.add t.stream request ;
        incr t.stream_explorer ;
        promise

  let shutdown t =
    while not @@ Eio.Stream.is_empty t.stream do
      (* Empty the worker request queue *)
      ignore @@ Eio.Stream.take_nonblocking t.stream
    done ;
    t.stream_explorer := 1 ;
    (* Adds a single shutdown request to the worker queue *)
    Eio.Stream.add t.stream Shutdown

  let push_request_lwt ~label ?(priority = 0) t fn params =
    let promise = push_request ~label ~priority t fn params in
    Lwt_eio.Promise.await_eio_result promise
end

(* Check:
   Crée une promesse qui doit calculer le check
   On crée une requête qui contient cette promesse
   On la donne à notre worker
   Notre worker la met dans une file de jobs
   Quand ce job est terminé:
    -
*)
