(** Base error type: any exception. *)
type error = exn

(** [('a, error list) result] *)
type 'a tzresult = ('a, error list) result

(** [error list] *)
type tztrace = error list

(** Time module.
    Uses [float] (seconds since Unix epoch) for portability. *)
module Time = struct
  module System = struct
    type t = float

    let now = Unix.gettimeofday

    module Span = struct
      (** Duration in seconds. *)
      type t = float
    end
  end
end

type worker_status =
  | Launching of Time.System.t
  | Running of Time.System.t
  | Closing of Time.System.t * Time.System.t
  | Closed of Time.System.t * Time.System.t * error list option

type request_status = {
  pushed : Time.System.t;
  treated : Time.System.t;
  completed : Time.System.t;
}

let pp_request_status fmt {pushed; treated; completed} =
  Format.fprintf fmt "{pushed: %.3f; treated: %.3f; completed: %.3f}" pushed treated completed

type worker_information = {
  instances_number : int;
  wstatus : worker_status;
  queue_length : int;
}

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
      the worker using {!push_request_and_wait}. In this case, the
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

(** Abstract interface for the time module *)
module type TIME = sig
  module System : sig
    (** Point in time. *)
    type t

    val now : unit -> t

    module Span : sig
      (** Duration. *)
      type t
    end
  end
end

(** Provide a module satisfying this signature to [Make] in order to
    instantiate the worker infrastructure. *)
module type PLATFORM = sig
  (** Base error type ([error] *)
  type error

  (** Time utilities.*)
  module Time : TIME

  (** Running status of an individual worker. *)
  type worker_status =
    | Launching of Time.System.t
    | Running of Time.System.t
    | Closing of Time.System.t * Time.System.t
    | Closed of Time.System.t * Time.System.t * error list option

  (** Per-request timing statistics. *)
  type request_status = {
    pushed : Time.System.t;
    treated : Time.System.t;
    completed : Time.System.t;
  }

  (** Introspection data for a worker group. *)
  type worker_information = {
    instances_number : int;
    wstatus : worker_status;
    queue_length : int;
  }

end

(** Instantiate the type infrastructure from a [PLATFORM].
    Open the resulting module inside a worker implementation. *)
module Make (P : PLATFORM) = struct
  (** The base error type. *)
  type error = P.error

  (** [('a, error list) result] . *)
  type 'a tzresult = ('a, error list) result

  (** [error list].  *)
  type tztrace = error list

  module Time = P.Time

  type worker_status = P.worker_status =
    | Launching of Time.System.t
    | Running of Time.System.t
    | Closing of Time.System.t * Time.System.t
    | Closed of Time.System.t * Time.System.t * error list option

  type request_status = P.request_status = {
    pushed : Time.System.t;
    treated : Time.System.t;
    completed : Time.System.t;
  }

  type worker_information = P.worker_information = {
    instances_number : int;
    wstatus : worker_status;
    queue_length : int;
  }
end

(** Module type for an abstract request-status used in event logging. *)
module type REQUEST_STATUS = sig
  type t

  val pp : Format.formatter -> t -> unit
end

(** Minimal structured event emitter.
    Events are written to stderr. No serialisation is required. *)
module Events = struct
  type level = Debug | Info | Notice | Warning | Error | Fatal

  let pp_level fmt lvl =
    Format.pp_print_string fmt
      (match lvl with
      | Debug -> "debug"
      | Info -> "info"
      | Notice -> "notice"
      | Warning -> "warning"
      | Error -> "error"
      | Fatal -> "fatal")

  (** An event descriptor: level, name, and a printer for the payload ['a]. *)
  type 'a t = {
    level : level;
    name : string;
    pp : Format.formatter -> 'a -> unit;
  }

  let emit ev v =
    Format.eprintf "[%a] %s: %a@." pp_level ev.level ev.name ev.pp v ;
    Lwt.return_unit

  let emit__dont_wait__use_with_care ev v =
    Format.eprintf "[%a] %s: %a@." pp_level ev.level ev.name ev.pp v

  let declare_0 ~section:_ ~name ~msg ~level () =
    {level; name; pp = (fun fmt () -> Format.pp_print_string fmt msg)}

  let declare_1 ~section:_ ~name ~msg:_ ~level ?(pp1 = fun _ _ -> ()) _field =
    {level; name; pp = pp1}

  let declare_2 ~section:_ ~name ~msg:_ ~level ?(pp1 = fun _ _ -> ())
      ?(pp2 = fun _ _ -> ()) _f1 _f2 =
    {
      level;
      name;
      pp = (fun fmt (a, b) -> Format.fprintf fmt "%a %a" pp1 a pp2 b);
    }

  let declare_3 ~section:_ ~name ~msg:_ ~level ?(pp1 = fun _ _ -> ())
      ?(pp2 = fun _ _ -> ()) ?(pp3 = fun _ _ -> ()) _f1 _f2 _f3 =
    {
      level;
      name;
      pp =
        (fun fmt (a, b, c) ->
          Format.fprintf fmt "%a %a %a" pp1 a pp2 b pp3 c);
    }
end