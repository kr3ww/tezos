open Lwt.Infix
module Header = Cohttp.Header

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

  let cpt = ref 0

  let handle_client ic oc conn spec =
    let read_request () =
      let () = Format.printf "read_request call [%d] %s@." !cpt __LOC__ in
      incr cpt;
      Request.read ic >>= function
      | `Eof ->
          let () = Format.printf "handle EOF %s@." __LOC__ in
          Lwt.return (`Close "request eof")
      | `Invalid data ->
          let () = Format.printf "handle invalid [%s] %s@." data __LOC__ in
          Log.err (fun m -> m "invalid input %s while handling client" data);
          Lwt.return (`Close "request invalid")
      | `Ok req ->
          let () = Format.printf "handle Ok %s@." __LOC__ in
          let body = read_body ic req in
          let () = Format.printf "Read body done %s@." __LOC__ in
          Lwt.return (`Input (body, req))
    in
    let handler = function
      | None ->
          let () = Format.printf "None %s@." __LOC__ in
          fst @@ Lwt.task ()
      | Some (body, req) -> (
          let () = Format.printf "handle Some %s@." __LOC__ in
          handle_request spec.callback conn req body >>= function
          | `Response (res, body) ->
              handle_response oc res body (fun () -> spec.conn_closed conn)
              >>= fun () ->
              Lwt.return
                (if Request.is_keep_alive req then `Continue
                else `Close "handler")
          | `Expert (res, io_handler) ->
              let () = Format.printf "Expert %s@." __LOC__ in
              Response.write_header res oc >>= fun () ->
              io_handler ic oc >>= fun () -> Lwt.return `Continue)
    in
    (* Keep reading from the input channel while the client is processing the request.
       If the EOF comes before the client finishes the processing, we will close the connection
       and notify the client so that it can clean up allocated resources.
       At first, we have no request to handle so we call handler() with None to keep it sleeping. *)
    let rec handle_request_loop request =
      (* read_request() can return None, None which means that the connection is closed and we need to stop.
         If we got a new request and its body, we stop handling of the old request (if there was any) and
         start handling of the new request.
         If we got the requst only, it means that the handler has finished the handling. *)
      let reader =
        match request with
        | None ->
            let () = Format.printf "- first call NONE%s@." __LOC__ in
            read_request ()
        | Some (_, r) ->
            if Request.is_keep_alive r then
              let () = Format.printf "- Some body + keep_alive %s@." __LOC__ in
              read_request ()
            else
              let () =
                Format.printf "- Some body + NOT keep_alive %s@." __LOC__
              in
              fst (Lwt.task ())
      and handler = handler request in
      Lwt.choose [ reader; handler ] >>= function
      | `Close str ->
          let () = Format.printf "Closing %s %s@." str __LOC__ in
          spec.conn_closed conn |> Lwt.return
      | `Input (body, req) ->
          let () = Format.printf "Input %s@." __LOC__ in
          handle_request_loop (Some (body, req))
      | `Continue -> (
          let () = Format.printf "Continue %s@." __LOC__ in
          reader >>= function
          | `Input (body, req) -> handle_request_loop (Some (body, req))
          | `Close _ -> spec.conn_closed conn |> Lwt.return)
    in
    handle_request_loop None

  let callback spec io_id ic oc =
    let conn_id = Cohttp.Connection.create () in
    let conn_closed () = spec.conn_closed (io_id, conn_id) in
    Lwt.catch
      (fun () ->
        IO.catch (fun () -> handle_client ic oc (io_id, conn_id) spec)
        >>= function
        | Ok () ->
            let () = Format.printf "--------------------- %s@." __LOC__ in
            Lwt.return_unit
        | Error e ->
            Log.info (fun m ->
                m "IO error while handling client: %a" IO.pp_error e);
            conn_closed ();
            Lwt.return_unit)
      (fun e ->
        conn_closed ();
        Lwt.fail e)
end
