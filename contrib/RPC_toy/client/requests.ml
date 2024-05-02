open Globals

(* Static services *)

let make_static_call endpoint =
  let* response, ansbody =
    Format.printf "Call COHTTP\n%!" ;
    Cohttp_lwt_unix.Client.call `GET (make_uri endpoint)
  in
  match Cohttp.Response.status response with
  | `OK -> Cohttp_lwt.Body.to_string ansbody
  | _ -> assert false

(* Streamed services *)

let rec consume_stream stream =
  let* element_opt = Lwt_stream.get stream in
  match element_opt with
  | Some data ->
      Printf.printf "Received data: %s\n%!" data ;
      consume_stream stream
  | None -> Lwt.return ()

let make_stream_call () =
  let* response, ansbody =
    Format.printf "Call COHTTP\n%!" ;
    Cohttp_lwt_unix.Client.call `GET (make_uri "stream")
  in
  match Cohttp.Response.status response with
  | `OK ->
      let stream = Cohttp_lwt.Body.to_stream ansbody in
      consume_stream stream
  | _ -> assert false
