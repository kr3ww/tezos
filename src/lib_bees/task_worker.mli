(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com       *)
(*                                                                           *)
(*****************************************************************************)

(** This module provides an easy-to-use generic worker in order to run
    computations in parallel.
 *)

module Name : sig
  val base : string list

  type t = string

  val encoding : string Data_encoding.encoding

  val pp : Format.formatter -> string -> unit

  val equal : 'a -> 'a -> bool
end

module Request : sig
  type ('a, 'b) t =
    | Closure : (string * (unit -> ('a, 'b) Result.t)) -> ('a, 'b) t
    | Application :
        (string * ('param -> ('result, 'error) Result.t) * 'param)
        -> ('result, 'error) t

  type view = string

  val encoding : string Data_encoding.encoding

  val pp : Format.formatter -> string -> unit

  val view : ('a, 'b) t -> string
end

module Types : sig
  type parameters = unit

  type state = unit
end

module Worker : sig
  include module type of Worker.MakeSingle (Name) (Request) (Types)
end

module Handlers :
  Worker.EIO_HANDLERS with type self = Worker.infinite Worker.queue Worker.t

(** [worker name domains] creates a worker to be used with {!val-launch_task}
    and {!val-launch_tasks} functions.

    Typically, one worker should be initialised at program launch, and reused
    during the whole program lifetime for parallelised computation. *)
val worker : string -> int -> (Handlers.self, Handlers.launch_error) result

(** [launch_task worker name func arg] create a request named [name] and
    executing [func args], and push it to [worker] queue, returning a promise
    for the request result. *)
val launch_task :
  _ Worker.queue Worker.t ->
  string ->
  ('a -> 'b) ->
  'a ->
  ('b, 'c Worker.message_error) result Lwt.t

(** [launch_tasks worker name func args] runs {!val-launch_task} for each
    each [arg] in [args], in parallel. *)
val launch_tasks :
  'a Worker.queue Worker.t ->
  string ->
  ('b -> 'c) ->
  'b list ->
  ('c, 'd Worker.message_error) result list Lwt.t
