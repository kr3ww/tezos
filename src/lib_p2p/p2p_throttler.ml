(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

type entry = {
  mutable count : int;
  mutable window_start : Time.System.t option;
  params : (int * float * float) option;
}

let no_throttle () = {count = 0; window_start = None; params = None}

let make_entry ~threshold ~window_s ~cooldown_s =
  {
    count = 0;
    window_start = None;
    params = Some (threshold, window_s, cooldown_s);
  }

let throttle ~conn_lost entry =
  let open Lwt_syntax in
  match entry.params with
  | None -> return_false
  | Some (n, window_s, cooldown_s) ->
      let now = Time.System.now () in
      let in_window =
        match entry.window_start with
        | None -> false
        | Some ws ->
            Ptime.Span.compare
              (Ptime.diff now ws)
              (Time.System.Span.of_seconds_exn window_s)
            < 0
      in
      if not in_window then (
        entry.window_start <- Some now ;
        entry.count <- 1 ;
        return_false)
      else (
        entry.count <- entry.count + 1 ;
        if entry.count > n then
          let* () =
            Lwt.choose
              [
                Lwt_unix.sleep cooldown_s;
                (* Watch for connection loss: without this, a dead peer with a
                   full message buffer would keep us busy sleeping for a long
                   time. The [Lwt.pause] gives the worker shutdown path (which
                   reacts to the same signal) a chance to cancel us before we
                   loop back. *)
                (let* () = conn_lost in
                 Lwt.pause ());
              ]
          in
          return_true
        else return_false)
