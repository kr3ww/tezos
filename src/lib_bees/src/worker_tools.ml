(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com       *)
(*                                                                           *)
(*****************************************************************************)

(** Base error type: any exception. *)
type error = exn

(** [('a, error list) result] *)
type 'a tzresult = ('a, error list) result

(** [error list] *)
type tztrace = error list

module type NAME = sig
  val base : string list

  type t

  val pp : Format.formatter -> t -> unit

  val equal : t -> t -> bool
end

module type View = sig
  type view

  val pp : Format.formatter -> view -> unit
end

module type REQUEST = sig
  (** The type of events.
      It is possible to wait for an event to be processed from outside
      the worker using [push_request_and_wait]. In this case, the
      handler for this event can return a value. The parameter is the
      type of this value. *)
  type ('response, 'error) t

  include View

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

(** Module type for an abstract request-status used in event logging. *)
module type REQUEST_STATUS = sig
  type t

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

  (** An event descriptor: level, name, and a printer for the payload ['a]. *)
  type 'a t = {
    level : level;
    name : string;
    pp : Format.formatter -> 'a -> unit;
  }

  val pp_level : Format.formatter -> level -> unit

  val emit : 'a t -> 'a -> unit Lwt.t

  val emit__dont_wait__use_with_care : 'a t -> 'a -> unit

  val declare_0 :
    ?section:string list ->
    ?prefix_name_with_section:bool ->
    name:string ->
    msg:string ->
    ?level:level ->
    unit ->
    unit t

  (** [declare_1 ~name ~msg (field, encoding)] declares an event whose payload is
      printed using [encoding], or [pp1] when provided. *)
  val declare_1 :
    ?section:string list ->
    ?prefix_name_with_section:bool ->
    name:string ->
    msg:string ->
    ?level:level ->
    ?pp1:(Format.formatter -> 'a -> unit) ->
    string * 'a encoding ->
    'a t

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
