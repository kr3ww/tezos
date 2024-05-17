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

  let handle_response ~keep_alive conn oc res body =
    IO.catch (fun () ->
        let flush = Response.flush res in
        Response.write ~flush
          (fun writer -> Body.write_body (Response.write_body writer) body)
          res oc)
    >>= function
    | Ok () ->
        if keep_alive then Lwt.return (Some conn) else Lwt.return None
    | Error e ->
        Log.info (fun m -> m "IO error while writing body: %a" IO.pp_error e);
        Lwt.return None

  let rec handle_client ic oc conn spec =
    let open Lwt.Syntax in
    let call_id = Random.int 10000 in
    let _, con = conn in
    let con_string = Cohttp.Connection.to_string con in
    Format.printf "error debug [pid: %d call_id: %d] ==> COHTTP lwt  server.ml Make.handle_client(%s)@." (Unix.getpid()) call_id con_string;
    let rec read_and_handle_req () = (
      Format.printf "error debug [pid: %d call_id: %d] ==> COHTTP lwt  server.ml Make.handle_client.read_and_handle_req(%s)@." (Unix.getpid()) call_id con_string;
      Request.read ic >>= function
      | `Eof ->
          Lwt.return None
      | `Invalid data ->
          Log.err (fun m -> m "invalid input %s while handling client" data);
          Lwt.return None
      | `Ok req -> (
          let body = read_body ic req in
          handle_request spec.callback conn req body >>= function
          | `Response (res, body) -> (
              let keep_alive = Request.is_keep_alive req in
              handle_response ~keep_alive conn oc res body >>= function
              | None -> Lwt.return None
              | Some conn -> read_and_handle_req ())
          | `Expert (res, io_handler) ->
              Response.write_header res oc >>= fun () ->
              io_handler ic oc >>= fun () -> read_and_handle_req ()))
    in
    let is_conn_closed ic =
      let open Lwt.Infix in
      (*  this sleep is CRITICAL. Otherwise we'll get Illegal_seek error *)
      let* _ = Lwt_unix.sleep 1.0 in
      Format.printf "error debug [pid: %d] ==> COHTTP lwt unix io.ml is_ic_closed()@." (Unix.getpid());
      IO.is_ic_closed ic >>= fun is_closed ->
        Format.printf "error debug [pid: %d] ==> COHTTP lwt unix io.ml is_ic_closed() - got soemthing! @." (Unix.getpid());
        if is_closed then
          (
            Format.printf "error debug [pid: %d] ==> COHTTP lwt unix io.ml is_ic_closed() -> EOF. stop@." (Unix.getpid());
            Lwt.return_none
          )
        else
          (
            Format.printf "error debug [pid: %d] ==> COHTTP lwt unix io.ml is_ic_closed() -> should NEVER happen ERROR@." (Unix.getpid());
            Lwt.return_none
          )
    in
    Lwt.pick [
      read_and_handle_req ();
      is_conn_closed ic
    ] >>= function
    | None ->  
      spec.conn_closed conn;
      (* Body.drain_body body ; *)
      Lwt.return_unit
    | Some _conn -> 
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

    let is_ic_closed = Lwt_io.is_closed
end
