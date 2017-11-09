
module Override : sig
  module Lwt : sig
    include module type of Lwt (* type 'a u was redefined *)
    with type 'a t = 'a Lwt.t
     and type 'a result = 'a Lwt.result
     and type 'a key = 'a Lwt.key

    val wait : ?name:string -> unit -> 'a Lwt.t * 'a u
    (** See [Lwt.wait].
        A suggested use of the [name] parameter is:
        [wait ~name:__LOC__ ()] *)

    val task : ?name:string -> unit -> 'a t * 'a u
    (** See [Lwt.task].
        A suggested use of the [name] parameter is:
        [task ~name:__LOC__ ()] *)

    val add_task_r : 'a u Lwt_sequence.t -> 'a t
    (* Not implemented *)

    val add_task_l : 'a u Lwt_sequence.t -> 'a t
    (* Not implemented *)

    (** Overriden functions: *)

    val wakeup : 'a u -> 'a -> unit
    (** See [Lwt.wakeup]. *)

    val wakeup_exn : 'a u -> exn -> unit
    (** See [Lwt.wakeup_exn]. *)

    val wakeup_later : 'a u -> 'a -> unit
    (** See [Lwt.wakeup_later]. *)

    val wakeup_later_exn : 'a u -> exn -> unit
    (** See [Lwt.wakeup_later_exn]. *)

    val waiter_of_wakener : 'a u -> 'a Lwt.t
    (** See [Lwt.waiter_of_wakener]. *)

    val wakeup_result : 'a u -> 'a result -> unit
    (** See [Lwt.wakeup_result]. *)

    val wakeup_later_result : 'a u -> 'a result -> unit
    (** See [wakeup_later_result]. *)

  end
end

val set_length : int -> unit
(** Set the maximum number of recorded backtraces *)

val print_trace : out_channel -> unit

val dump_trace : unit -> string
(** Dumps the trace in a file and returns the filename *)

val enabled : bool
