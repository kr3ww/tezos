(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

type t

type error += Overfull_waiting_list

type filling_info = Free_space of int | Full_with_wait_queue of int

(** [create max] creates a semaphore with [max] spot. *)
val create : int -> t

(** [acquire t] outputs a promise which resolves when it got a spot in the semaphore [t]. *)
val acquire : t -> unit Lwt.t

(** [release t] frees a spot in the semaphore [t] and returns. *)
val release : t -> unit Lwt.t

(** [get_filling_info t] outputs the wait queue length if [t] is full,
    the free space if [t] is not full, and
    fails if the free space and the wait queue length of [t] are non-zero simultaneously. *)
val get_filling_info : t -> (filling_info, tztrace) Lwt_result.t

(** [is_overfull t] fails with [Overfull_waiting_list] if the waiting list is longer than the size of semaphore. *)
val is_overfull : t -> (unit, error trace) result Lwt.t
