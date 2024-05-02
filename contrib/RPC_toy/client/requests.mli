(* [make_static_call endpoint] uses the [endpoint] argument to craft an
   url which it will use to retrieve the data from the server *)
val make_static_call : string -> string Lwt.t

(* [make_stream_call] consumes the stream retreaved from the server *)
val make_stream_call : unit -> unit Lwt.t
