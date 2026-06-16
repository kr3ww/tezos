(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com       *)
(*                                                                           *)
(*****************************************************************************)

type error = exn

(** [('a, error list) result] *)
type 'a tzresult = ('a, error list) result

(** [error list] *)
type tztrace = error list

(** {2 Parameters to build a worker group} *)

(** The name of the group of workers corresponding to an instantiation
    of [Make], as well as the name of each worker in that group. *)
module type NAME = sig
  (** The name/path of the worker group *)
  val base : string list

  (** The abstract name of a single worker *)
  type t

  (** Pretty printer for displaying the worker name *)
  val pp : Format.formatter -> t -> unit

  (** Equality function for worker names *)
  val equal : t -> t -> bool
end

(** {2 Types for the worker event loop} *)

(** The type of views for the worker event loop. *)
module type View = sig
  type view

  val pp : Format.formatter -> view -> unit
end

(** The type of messages that are fed to the worker's event loop. *)
module type REQUEST = sig
  (** The type of events.
      It is possible to wait for an event to be processed from outside
      the worker using [push_request_and_wait]. In this case, the
      handler for this event can return a value. The parameter is the
      type of this value. *)
  type ('response, 'error) t

  (** The type of views for the request. *)
  type view

  (** Pretty-print a view of the request. *)
  val pp : Format.formatter -> view -> unit

  (** The projection function from full request to simple views. *)
  val view : ('response, 'error) t -> view
end

(** The (imperative) state of the event loop. *)
module type TYPES = sig
  (** The internal state that is passed to the event handlers. *)
  type state

  (** The parameters provided when launching a new worker. *)
  type parameters
end

(** The type for representing the status of a request. *)
module type REQUEST_STATUS = sig
  type t

  (** Pretty-print the status of a request. *)
  val pp : Format.formatter -> t -> unit
end

module type ENCODING = sig
  type 'a t

  val string : string t

  val int : int t

  val bool : bool t

  val float : float t

  val int32 : int32 t

  val int64 : int64 t

  val of_pp : (Format.formatter -> 'a -> unit) -> 'a t

  val pp : 'a t -> Format.formatter -> 'a -> unit
end

(** Interface for event modules.
    Implementations provide both the emission primitives and the
    declaration helpers. *)
module type EVENT = sig
  type level = Debug | Info | Notice | Warning | Error | Fatal

  type 'a encoding

  type 'a t = {
    level : level;
    name : string;
    pp : Format.formatter -> 'a -> unit;
  }

  (** Pretty-print the level of an event. *)
  val pp_level : Format.formatter -> level -> unit

  (** Emit an instance of an event. *)
  val emit : 'a t -> 'a -> unit Lwt.t

  (** Emit an instance of an event but do not wait for completion. Only use if
      you really need to not wait for logging resolution before continuing. May
      cause increased memory usage and out-of-order log messages. *)
  val emit__dont_wait__use_with_care : 'a t -> 'a -> unit

  (** Declare an event with no parameters. *)
  val declare_0 :
    ?section:string list ->
    ?prefix_name_with_section:bool ->
    name:string ->
    msg:string ->
    ?level:level ->
    unit ->
    unit t

  (** Declare an event with one parameter. *)
  val declare_1 :
    ?section:string list ->
    ?prefix_name_with_section:bool ->
    name:string ->
    msg:string ->
    ?level:level ->
    ?pp1:(Format.formatter -> 'a -> unit) ->
    string * 'a encoding ->
    'a t

  (** Declare an event with two parameters. *)
  val declare_2 :
    ?section:string list ->
    ?prefix_name_with_section:bool ->
    name:string ->
    msg:string ->
    ?level:level ->
    ?pp1:(Format.formatter -> 'a -> unit) ->
    ?pp2:(Format.formatter -> 'b -> unit) ->
    string * 'a encoding ->
    string * 'b encoding ->
    ('a * 'b) t

  (** Declare an event with three parameters. *)
  val declare_3 :
    ?section:string list ->
    ?prefix_name_with_section:bool ->
    name:string ->
    msg:string ->
    ?level:level ->
    ?pp1:(Format.formatter -> 'a -> unit) ->
    ?pp2:(Format.formatter -> 'b -> unit) ->
    ?pp3:(Format.formatter -> 'c -> unit) ->
    string * 'a encoding ->
    string * 'b encoding ->
    string * 'c encoding ->
    ('a * 'b * 'c) t
end
