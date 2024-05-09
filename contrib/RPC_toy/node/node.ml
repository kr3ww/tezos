(* Server running and accepting requests
   Endpoints:
     - '/self' - self-loops
     - '/version' - returns the current version written in a special file from the disk
     - '/stream'  - returns a stream that periodically prints a ping message *)

open Globals
open Cohttp
open Cohttp_lwt_unix

let read_file filename = Lwt_io.(with_file ~mode:Input filename read)

(* Produces a ping message every couple of seconds *)
let ping_response_body =
  let stream, push = Lwt_stream.create () in
  let rec produce_data () =
    let* () = Lwt_unix.sleep 3.0 in
    push (Some "PING!\n%!") ;
    produce_data ()
  in
  let _ = produce_data () in
  Cohttp_lwt.Body.of_stream stream

let callback (_, con) req _body =
  (* Trace *)
  let con_string = Cohttp.Connection.to_string con ^ "\n%!" in
  Format.printf "CALLED on %s\n%!" con_string ;

  let uri = req |> Request.uri |> Uri.path in
  match uri with
  (* Self-call *)
  | "/self" ->
      let rec get_busy () =
        let* () = Lwt_unix.sleep 1.0 in
        Format.printf "I slept @." ;
        get_busy ()
      in
      get_busy ()
  (* Static call *)
  | "/version" ->
      let headers = Header.init_with "content-type" "application/json" in
      let* version_content = read_file version_file in
      let response_body =
        Printf.sprintf {|{"version": "%s"}|} (String.trim version_content)
      in
      Server.respond_string ~status:`OK ~body:response_body ~headers ()
  (* Streamed call *)
  | "/stream" ->
      let headers = Header.init_with "content-type" "text/plain" in
      Server.respond ~status:`OK ~body:ping_response_body ~headers ()
  (* Unknown call *)
  | _ -> Server.respond_string ~status:`Not_found ~body:"Not found" ()

let start_server () =
  let server =
    Server.create
      ~mode:(`TCP (`Port port))
      (Server.make
         ~conn_closed:(fun (_, con) ->
           (* Trace *)
           let con_string = Cohttp.Connection.to_string con in
           Format.printf "CLOSED on %s\n%!" con_string)
         ~callback
         ())
  in
  Printf.printf "Server running on port %d\n%!" port ;
  server

let () = Lwt_main.run (start_server ())
