open Lwt.Infix
module Header = Cohttp.Header

let (let*) = Lwt.bind

module Make (IO : S.IO) = struct
  module IO = IO
  module Request = Make.Request (IO)
  module Response = Make.Response (IO)

  let src = Logs.Src.create "cohttp.lwt.server" ~doc:"Cohttp Lwt server module"

  module Log = (val Logs.src_log src : Logs.LOG)

  type conn = IO.conn * Cohttp.Connection.t

  type response_action =
    [ `Expert of Cohttp.Response.t * (IO.ic -> IO.oc -> unit Lwt.t)
    | `Response of Cohttp.Response.t * Body.t ]

  type t = {
    callback : conn -> Cohttp.Request.t -> Body.t -> response_action Lwt.t;
    conn_closed : conn -> unit;
  }

  let make_response_action ?(conn_closed = ignore) ~callback () =
    { conn_closed; callback }

  let make ?conn_closed ~callback () =
    let callback conn req body =
      callback conn req body >|= fun rsp -> `Response rsp
    in
    make_response_action ?conn_closed ~callback ()

  let make_expert ?conn_closed ~callback () =
    let callback conn req body =
      callback conn req body >|= fun rsp -> `Expert rsp
    in
    make_response_action ?conn_closed ~callback ()

  module Transfer_IO = Cohttp__Transfer_io.Make (IO)

  (* Deprecated *)
  let resolve_local_file ~docroot ~uri =
    Cohttp.Path.resolve_local_file ~docroot ~uri

  let respond ?headers ?(flush = true) ~status ~body () =
    let encoding =
      match headers with
      | None -> Body.transfer_encoding body
      | Some headers -> (
          match Header.get_transfer_encoding headers with
          | Cohttp.Transfer.Unknown -> Body.transfer_encoding body
          | t -> t)
    in
    let res = Response.make ~status ~flush ~encoding ?headers () in
    Lwt.return (res, body)

  let respond_string ?(flush = true) ?headers ~status ~body () =
    let res =
      Response.make ~status ~flush
        ~encoding:(Cohttp.Transfer.Fixed (Int64.of_int (String.length body)))
        ?headers ()
    in
    let body = Body.of_string body in
    Lwt.return (res, body)

  let respond_error ?headers ?(status = `Internal_server_error) ~body () =
    respond_string ?headers ~status ~body:("Error: " ^ body) ()

  let respond_redirect ?headers ~uri () =
    let headers =
      match headers with
      | None -> Header.init_with "location" (Uri.to_string uri)
      | Some h -> Header.add_unless_exists h "location" (Uri.to_string uri)
    in
    respond ~headers ~status:`Found ~body:`Empty ()

  let respond_need_auth ?headers ~auth () =
    let headers = match headers with None -> Header.init () | Some h -> h in
    let headers = Header.add_authorization_req headers auth in
    respond ~headers ~status:`Unauthorized ~body:`Empty ()

  let respond_not_found ?uri () =
    let body =
      match uri with
      | None -> "Not found"
      | Some uri -> "Not found: " ^ Uri.to_string uri
    in
    respond_string ~status:`Not_found ~body ()

  let read_body ic req =
    match Request.has_body req with
    | `Yes ->
        let reader = Request.make_body_reader req ic in
        let body_stream = Body.create_stream Request.read_body_chunk reader in
        Body.of_stream body_stream
    | `No | `Unknown -> `Empty

  let handle_request callback conn req body =
    Log.debug (fun m -> m "Handle request: %a." Request.pp_hum req);
    Lwt.finalize
      (fun () ->
        Lwt.catch
          (fun () -> callback conn req body)
          (function
            | Out_of_memory -> Lwt.fail Out_of_memory
            | exn ->
                Log.err (fun f ->
                    f "Error handling %a: %s" Request.pp_hum req
                      (Printexc.to_string exn));
                respond_error ~body:"Internal Server Error" () >|= fun rsp ->
                `Response rsp))
      (fun () -> Body.drain_body body)

  let handle_response oc res body conn_closed =
    IO.catch (fun () ->
        let flush = Response.flush res in
        Response.write ~flush
          (fun writer -> Body.write_body (Response.write_body writer) body)
          res oc)
    >>= function
    | Ok () -> Lwt.return_unit
    | Error e ->
        Log.info (fun m -> m "IO error while writing body: %a" IO.pp_error e);
        conn_closed ();
        Body.drain_body body

  let rec handle_client ic oc conn spec =
    let _, con = conn in
    let call_id = Random.int 10000 in
    let con_string = Cohttp.Connection.to_string con in
    Format.printf "error debug [pid: %d call_id:%d] ==> COHTTP lwt  server.ml Make.handle_client(%s)@." (Unix.getpid())  call_id con_string;
    let read_request () = (
      Format.printf "error debug [pid: %d call_id:%d] ==> COHTTP lwt  server.ml Make.handle_client.read_request(%s)@." (Unix.getpid())  call_id con_string;
      Request.read ic >>= function
      | `Eof ->
          Format.printf "error debug [pid: %d call_id:%d] ==> COHTTP lwt  server.ml Make.handle_client.read_request(%s) EOF@." (Unix.getpid())  call_id con_string;
          Lwt.return (None, None)
      | `Invalid data ->
          Format.printf "error debug [pid: %d call_id:%d] ==> COHTTP lwt  server.ml Make.handle_client.read_request(%s) Invalid input %s@." (Unix.getpid())  call_id con_string data;
          Log.err (fun m -> m "invalid input %s while handling client" data);
          Lwt.return (None, None)
      | `Ok req ->
          Format.printf "error debug [pid: %d call_id:%d] ==> COHTTP lwt  server.ml Make.handle_client.read_request(%s) Ok -> read_body()@." (Unix.getpid())  call_id con_string;
          let body = read_body ic req in
          Lwt.return (Some body, Some req)
      )
    in 
    let handler request =
      match request with
      | None -> 
        Format.printf "error debug [pid: %d call_id:%d] ==> COHTTP lwt  server.ml Make.handle_client.handler(%s) waiting for the request...@." (Unix.getpid())  call_id con_string;
        (* Bind on a never-resolved promise ensures this call never returns,
           meaning no block will ever be produced. *)
        let task, _ = Lwt.task () in
        let* () = task in
        Lwt.return (None, None)
      | Some (body, req) -> (
        Format.printf "error debug [pid: %d call_id:%d] ==> COHTTP lwt  server.ml Make.handle_client.handler(%s) -> handle_request()@." (Unix.getpid())  call_id con_string;
        handle_request spec.callback conn req body >>= function
        | `Response (res, body) ->
            Format.printf "error debug [pid: %d call_id:%d] ==> COHTTP lwt  server.ml Make.handle_client.handler(%s) -> handle_response()@." (Unix.getpid())  call_id con_string;
            handle_response oc res body (fun () -> spec.conn_closed conn) >>= fun () ->
            Lwt.return (None, Some req)
        | `Expert (res, io_handler) ->
            Format.printf "error debug [pid: %d call_id:%d] ==> COHTTP lwt  server.ml Make.handle_client.handler(%s) -> write_header()@." (Unix.getpid())  call_id con_string;
            Response.write_header res oc >>= fun () ->
              io_handler ic oc >>= fun () -> handle_client ic oc conn spec >>= fun () ->
              Lwt.return (None, Some req))
    in
    (* Keep reading from the input channel while the client is processing the request.
      If the EOF comes before the client finishes the processing, we will close the connection
      and notify the client so that it can clean up allocated resources. 
      At first, we have no request to handle so we call handler() with None to keep it sleeping. *)
    let rec handle_request_loop request = (
      (* read_request() can return None, None which means that the connection is closed and we need to stop.
         If we got a new request and its body, we stop handling of the old request (if there was any) and
         start handling of the new request.
         If we got the requst only, it means that the handler has finished the handling. *)
        let* handle_result = Lwt.pick [
          read_request () ;
          handler request
        ] in
        Format.printf "error debug [pid: %d call_id:%d] ==> COHTTP lwt  server.ml Make.handle_client.handle_request_loop.pick(%s) - exit@." (Unix.getpid())  call_id con_string;
        match handle_result with
        | None, None -> 
            Format.printf "error debug [pid: %d call_id:%d] ==> COHTTP lwt  server.ml Make.handle_client.handle_request_loop(%s) None -> conn_closed()@." (Unix.getpid())  call_id con_string;
            spec.conn_closed conn;
            Lwt.return_unit
        | Some body, Some req ->
          Format.printf "error debug [pid: %d call_id:%d] ==> COHTTP lwt  server.ml Make.handle_client.handle_request_loop(%s) -> got request -> handle_request_loop()@." (Unix.getpid())  call_id con_string;
          let*  () = handle_request_loop (Some (body, req)) in
          Lwt.return_unit
        | None, Some req ->
          Format.printf "error debug [pid: %d call_id:%d] ==> COHTTP lwt  server.ml Make.handle_client.handle_request_loop(%s) - done handling request@." (Unix.getpid())  call_id con_string;
          let keep_alive = Request.is_keep_alive req in
          if keep_alive then (
            Format.printf "error debug [pid: %d call_id:%d] ==> COHTTP lwt  server.ml Make.handle_client.handle_request_loop() -> keep_alive=true -> handle_request_loop()@." (Unix.getpid()) call_id;
            handle_request_loop None )
          else (
            Format.printf "error debug [pid: %d call_id:%d] ==> COHTTP lwt  server.ml Make.handle_client.handle_request_loop() -> keep_alive=false conn_closed()@." (Unix.getpid()) call_id;
            let () = spec.conn_closed conn in
            Lwt.return_unit )
        )
    in
    let* () = handle_request_loop None in
    Lwt.return_unit

  let callback spec io_id ic oc =
    let conn_id = Cohttp.Connection.create () in
    let conn_closed () = spec.conn_closed (io_id, conn_id) in
    Lwt.catch
      (fun () ->
        IO.catch (fun () -> handle_client ic oc (io_id, conn_id) spec)
        >>= function
        | Ok () -> Lwt.return_unit
        | Error e ->
            Log.info (fun m ->
                m "IO error while handling client: %a" IO.pp_error e);
            conn_closed ();
            Lwt.return_unit)
      (fun e ->
        conn_closed ();
        Lwt.fail e)
end
