(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2022-2025 Nomadic Labs. <contact@nomadic-labs.com>          *)
(*                                                                           *)
(*****************************************************************************)

type error = exn

type 'a tzresult = ('a, error list) result

type tztrace = error list

type 'a trace = 'a list

type void = |

type failure = Simple | Crash | RaiseExn

module Request = struct
  type ('a, 'b) t =
    | RqA : int -> (unit, string option) t
    | RqB : (unit, void) t
    | RqErr : failure -> (unit, [`SimpleError | `CrashError]) t

  type view = View : _ t -> view

  let view req = View req

  let pp ppf (View r) =
    match r with
    | RqA i -> Format.fprintf ppf "RqA %d" i
    | RqB -> Format.fprintf ppf "RqB"
    | RqErr _ -> Format.fprintf ppf "RqErr"
end

module Name = struct
  type t = string

  let base = ["base"]

  let pp fmt = Format.fprintf fmt "%s"

  let equal = ( = )
end

module Types = struct
  type parameters = int

  (** An accumulated history of completed requests modified by
      [on_completion] *)
  type state = string list ref
end

module Encoding = struct
  type 'a t = 'a Repr.t

  let string = Repr.string

  let int = Repr.int

  let bool = Repr.bool

  let float = Repr.float

  let int32 = Repr.int32

  let int64 = Repr.int64

  let conv : ('a -> 'b) -> ('b -> 'a) -> 'b t -> 'a t =
   fun f_to f_from base -> Repr.map base f_from f_to

  let of_pp : (Format.formatter -> 'a -> unit) -> 'a t =
   fun pp ->
    Repr.map
      ~pp
      string
      (fun _ -> failwith "Encoding.of_pp: decoding not supported")
      (Format.asprintf "%a" pp)

  let pp encoding fmt x = Repr.pp encoding fmt x
end

module Events = Stderr_event.Make (Encoding)
module Worker =
  Tezos_bees.Worker.MakeSingle (Name) (Request) (Types) (Encoding) (Events)

let emit_event section_name =
  let ev =
    Events.declare_1
      ~section:[section_name]
      ~name:"request_received"
      ~msg:"request received: {request}"
      ~level:Notice
      ("request", Encoding.of_pp Request.pp)
  in
  fun view -> Events.emit ev view

exception TzCrashError

module Assert = struct
  let assert_true msg b = if not b then Alcotest.fail msg

  let equal expected actual =
    if expected <> actual then Alcotest.fail "values not equal"

  let equal_list expected actual =
    if expected <> actual then Alcotest.fail "lists not equal"
end

module Lwt_result_syntax = struct
  let ( let* ) = Lwt_result.bind

  let ( let*! ) x f = Lwt.bind x f

  let return = Lwt_result.return

  let return_unit = Lwt_result.return ()
end

module Lwt_syntax = struct
  let ( let* ) = Lwt.bind

  let return = Lwt.return

  let return_unit = Lwt.return_unit
end

module Result_syntax = struct
  let ( let* ) = Result.bind

  let return x = Ok x

  let return_unit = Ok ()
end

let qcheck_eq' ~expected ~actual ~eq ~pp () =
  if eq expected actual then true
  else QCheck2.Test.fail_reportf "Expected: %a@\nGot: %a" pp expected pp actual
