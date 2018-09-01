(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2018 Dynamic Ledger Solutions, Inc. <contact@tezos.com>     *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

module Field : sig
  type value =
    | Float of float
    | String of string
    | Bool of bool
    | Int of int64

  val pp_value : Format.formatter -> value -> unit
  val string_of_value : value -> string

  type t = {
    k: string;
    v: value;
  }

  val pp : Format.formatter -> t -> unit
  val to_string : t -> string
  val create : k:string -> v:value -> t

  val key : t -> string
  val value : t -> value
end

module Point : sig
  type t = {
    measurement: string;
    fields: Field.t list;
    tags: (string * string) list;
    timestamp: Ptime.t option
  }

  val pp : Format.formatter -> t -> unit
  val to_string : t -> string

  val create :
    ?timestamp:Ptime.t ->
    ?fields:Field.t list ->
    ?tags:(string * string) list ->
    string -> t

  val fields : t -> Field.t list
  val tags : t -> (string * string) list
  val measurement : t -> string
  val timestamp : t -> Ptime.t option
end

val scheme : string
(** Name of this logger scheme: "influxdb". *)

val tapf :
  Uri.t -> (Logging.log_message -> unit Lwt.t) tzresult Lwt.t
(** [tapf url] returns a tap function suitable to be passed to
    [Logging.tap], which records log events in the InfluxDB database at
    [uri].

    The InfluxDB point will use the module name as `measurement`, the
    hostname, the log level and event name as `tags`, and the other
    tags as `fields`.  *)

val custom_tapf :
  ?f:(hostname:string -> Logging.log_message -> Point.t option) ->
  Uri.t -> (Logging.log_message -> unit Lwt.t) tzresult Lwt.t
(** [custom_tapf ?f uri] returns a tap function suitable to be passed
    to [Logging.tap], which records log events in the InfluxDB database
    at [uri]. It uses [f] to convert a [log_message] into an InfluxDB
    point. *)
