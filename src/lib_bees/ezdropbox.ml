(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com       *)
(*                                                                           *)
(*****************************************************************************)

type 'a message_error =
  | Closed of TzPervasives.error list option
  | Request_error of 'a
  | Any of exn

module type Dropbox_P = sig
  type input

  type output

  type error

  val name : string

  val domains : int

  val on_request : input -> output

  val merge : input -> input -> input
end

module type Dropbox = sig
  type input

  type output

  type error

  val put_request : input -> unit

  val put_request_eio : input -> unit

  val put_request_and_wait : input -> (output, error message_error) result Lwt.t

  val put_request_and_wait_eio :
    input -> (output, error message_error) result Eio.Promise.t
end

module Dropbox (P : Dropbox_P) :
  Dropbox
    with type input = P.input
     and type output = P.output
     and type error = P.error = struct
  type input = P.input

  type output = P.output

  type error = P.error

  module Name = struct
    let base = ["task"]

    type t = string

    let encoding = Data_encoding.string

    let pp = Format.pp_print_string

    let equal = ( = )
  end

  module Request = struct
    type (_, _) t = Tasks : {params : input} -> (output, P.error) t

    type view = string

    let encoding = Data_encoding.string

    let pp = Format.pp_print_string

    let view (type a b) (req : (a, b) t) : view =
      match req with Tasks _ -> "tasks(" ^ P.name ^ ")"
  end

  type ('a, 'b) request = ('a, 'b) Request.t =
    | Tasks : {params : input} -> (output, error) request

  module Types = struct
    type parameters = unit

    type state = unit
  end

  module Worker = Worker.MakeSingle (Name) (Request) (Types)

  type t = Worker.dropbox Worker.t

  module Handlers : Worker.EIO_HANDLERS with type self = t = struct
    type self = t

    let on_request : type a b. self -> (a, b) request -> (a, b) result =
     fun _ (Tasks {params; _}) -> Ok (P.on_request params)

    type launch_error

    let on_launch _ _ _ = Ok ()

    (* Return [Ok ()] in any case so that the worker does not crash if a request
       fails. *)
    let on_error _ _ _ _ = Ok ()

    let on_completion _ _ _ _ = ()

    let on_no_request _ = ()

    let on_close _ = ()
  end

  let map_error : 'a Worker.message_error -> 'a message_error = function
    | Closed x -> Closed x
    | Request_error x -> Request_error x
    | Any x -> Any x

  let worker =
    let table =
      let open Worker in
      let merge _w (Any_request (neu, neu_metadata)) (old : _ option) =
        let r, metadata =
          match (neu, old) with
          | _t1, None -> (neu, neu_metadata)
          | Tasks t1, Some (Any_request (Tasks t2, metadata)) ->
              (Tasks {params = P.merge t1.params t2.params}, metadata)
        in
        Some (Worker.Any_request (r, metadata))
      in
      Worker.create_table (Dropbox {merge})
    in
    match
      Worker.launch_eio
        ~domains:P.domains
        table
        ~name:P.name
        ()
        (module Handlers)
    with
    | Ok worker -> worker
    | Error _err -> raise (Failure "Failed to launch")

  let put_request params = Worker.Dropbox.put_request worker (Tasks {params})

  let put_request_eio params =
    Worker.Dropbox.put_request_eio worker (Tasks {params})

  let put_request_and_wait params =
    Worker.Dropbox.put_request_and_wait worker (Tasks {params})
    |> Lwt.map (Result.map_error map_error)

  let put_request_and_wait_eio params =
    let t, u = Eio.Promise.create () in
    Eio.Switch.run (fun sw ->
        Eio.Fiber.fork ~sw (fun () ->
            let r =
              Worker.Dropbox.put_request_and_wait_eio worker (Tasks {params})
              |> Eio.Promise.await
            in
            Eio.Promise.resolve u (Result.map_error map_error r))) ;
    t
end

type ('input, 'output, 'error) dropbox = {
  put_request : 'input -> unit;
  put_request_eio : 'input -> unit;
  put_request_and_wait : 'input -> ('output, 'error message_error) result Lwt.t;
  put_request_and_wait_eio :
    'input -> ('output, 'error message_error) result Eio.Promise.t;
}

let dropbox :
    type input0 output0 error0.
    name:string ->
    on_request:(input0 -> output0) ->
    merge:(input0 -> input0 -> input0) ->
    (input0, output0, error0) dropbox =
 fun ~name ~on_request ~merge ->
  let module D = Dropbox (struct
    type input = input0

    type output = output0

    type error = error0

    let name = name

    let domains = 1

    let on_request = on_request

    let merge = merge
  end) in
  {
    put_request = D.put_request;
    put_request_eio = D.put_request_eio;
    put_request_and_wait = D.put_request_and_wait;
    put_request_and_wait_eio = D.put_request_and_wait_eio;
  }
