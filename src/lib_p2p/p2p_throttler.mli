(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Per-event throttling state with cancellation on connection loss.

    A throttler entry counts events landing in a sliding window of [window_s]
    seconds. Once the count exceeds [threshold] within the current window,
    [throttle] sleeps for [cooldown_s] seconds before returning, so callers
    naturally rate-limit the producer. The sleep is cancelled by a
    [conn_lost] signal so a dead peer cannot keep us busy sleeping on its
    behalf. *)

type entry

(** [no_throttle ()] returns an entry that never throttles: [throttle]
    on such an entry returns [false] immediately. *)
val no_throttle : unit -> entry

(** [make_entry ~threshold ~window_s ~cooldown_s] creates an entry that
    allows at most [threshold] events per [window_s]-second window; when
    the threshold is exceeded, [throttle] sleeps for [cooldown_s] seconds.

    A "minimum interval of [s] seconds between events" is expressed as
    [make_entry ~threshold:1 ~window_s:s ~cooldown_s:s]. *)
val make_entry : threshold:int -> window_s:float -> cooldown_s:float -> entry

(** [throttle ~conn_lost entry] accounts for one event in [entry]'s
    current window. If that pushes the count strictly above the
    threshold, the call sleeps for [cooldown_s] seconds (or until
    [conn_lost] resolves, whichever comes first) and returns [true].
    Otherwise it returns [false] immediately. *)
val throttle : conn_lost:unit Lwt.t -> entry -> bool Lwt.t
