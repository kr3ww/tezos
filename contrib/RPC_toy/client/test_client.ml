open Globals
open Requests

(* Parsing of the possible RPC commands *)
let () =
  let args = Sys.argv in
  match Array.length args with
  | 3 when args.(1) = "get" && args.(2) = "version" ->
      Lwt_main.run
        (let* version = make_static_call "version" in
         Lwt_io.printl version)
  | 3 when args.(1) = "get" && args.(2) = "stream" ->
      Lwt_main.run (make_stream_call ())
  | _ -> Printf.printf "Usage: dummy_rpc_client get version\n"
