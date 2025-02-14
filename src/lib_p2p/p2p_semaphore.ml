(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

type error += Full_waiting_queue

let () =
  let description =
    "Not only the maximum number of connection has been reached, but the \
     waiting queue for connections is already full."
  in
  register_error_kind
    `Permanent
    ~id:"p2p.semaphore.Full_waiting_queue"
    ~title:"Connection rejected since waiting queue is full"
    ~description
    ~pp:(fun ppf () -> Format.fprintf ppf "%s" description)
    Data_encoding.empty
    (function Full_waiting_queue -> Some () | _ -> None)
    (fun () -> Full_waiting_queue)

type t = {
  max : int;
  mutable free : int;
  lock : Lwt_mutex.t;
      (** If several elements are trying to get an element in the semaphore,
      we use the lock to avoid race condition, especially,
      since we do not want several threads to simultaneously see [free=1]
      and both take the same spot in the semaphore. *)
  releaser : unit Lwt_condition.t;
  mutable wait_queue_length : int;
}

type filling_info = Free_space of int | Full_with_wait_queue of int

let create max =
  {
    max;
    free = max;
    lock = Lwt_mutex.create ();
    releaser = Lwt_condition.create ();
    wait_queue_length = 0;
  }

(** Outputs a promise which resolves when it got a place in the semaphore. *)
let acquire t =
  Lwt_mutex.with_lock t.lock (fun () ->
      let rec wait_for_slot () =
        if t.free > 0 then (
          t.free <- t.free - 1 ;
          Lwt.return_unit)
        else
          let open Lwt_syntax in
          (* We add the element in the wait_queue until the releaser triggers. *)
          t.wait_queue_length <- t.wait_queue_length + 1 ;
          let* () = Lwt_condition.wait ~mutex:t.lock t.releaser in
          (* When the releaser triggers, we put the element out of the wait_queue and wait for a slot again.*)
          t.wait_queue_length <- t.wait_queue_length - 1 ;
          wait_for_slot ()
      in
      wait_for_slot ())

(** Free a place in the semaphore and returns. *)
let release t =
  Lwt_mutex.with_lock t.lock (fun () ->
      t.free <- t.free + 1 ;
      Lwt_condition.broadcast t.releaser () ;
      Lwt.return_unit)

let get_filling_info t =
  match (t.free, t.wait_queue_length) with
  | 0, wait_queue_length ->
      Lwt_result.return (Full_with_wait_queue wait_queue_length)
  | free, 0 -> Lwt_result.return (Free_space free)
  | _ ->
      failwith
        "It should not happen that both free space and wait queue length are \
         simultaneously non-zero."

let is_overfull t = fail_when (t.wait_queue_length > t.max) Full_waiting_queue
