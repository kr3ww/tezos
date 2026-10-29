(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Stdlib_unix stalling-promise watchdog
   Invocation:   dune exec src/lib_stdlib_unix/test/main.exe -- \
                   --file test_event_on_stalling_promise.ml
   Subject:      [Utils.event_on_stalling_promise]'s [on_resolved] callback:
                 it must run exactly when the monitored promise stalled long
                 enough to emit at least one warning, and forward the promise's
                 result unchanged.
*)

(* Run [event_on_stalling_promise] over [f], counting the stall warnings and
   capturing the [on_resolved] argument (the resolved result and the reported
   elapsed time), if any. *)
let run ~initial_delay ~f () =
  let open Lwt.Syntax in
  let stall_events = ref 0 in
  let on_resolved = ref None in
  let* result =
    Utils.event_on_stalling_promise
      ~initial_delay
      ~event:(fun _sum ->
        incr stall_events ;
        Lwt.return_unit)
      ~on_resolved:(fun r elapsed ->
        on_resolved := Some (r, elapsed) ;
        Lwt.return_unit)
      f
  in
  Lwt.return (result, !stall_events, !on_resolved)

let () =
  Tezt_core.Test.register
    ~__FILE__
    ~title:"event_on_stalling_promise: on_resolved fires only after stalling"
    ~tags:["stdlib_unix"; "stalling"; "watchdog"]
  @@ fun () ->
  let open Lwt.Syntax in
  (* 1. A promise that resolves before [initial_delay] never stalls, so no
     warning is emitted and [on_resolved] must not run — the fast, common path
     stays silent. *)
  let* result, stalls, on_resolved =
    run ~initial_delay:100. ~f:(Lwt.return (Ok 42)) ()
  in
  if stalls <> 0 then
    Tezt_core.Test.fail
      "a promise that resolves at once emitted %d warning(s)"
      stalls ;
  if Option.is_some on_resolved then
    Tezt_core.Test.fail "on_resolved ran for a non-stalling promise" ;
  (match result with
  | Ok 42 -> ()
  | _ -> Tezt_core.Test.fail "the watchdog altered a fast promise's result") ;
  (* 2. A promise that resolves *after* the first warning: [on_resolved] must
     run with the untouched result and a non-negative elapsed. The first warning
     fires at [initial_delay *. factor] (~0.024s), well before the 0.1s
     resolution timer, so this holds regardless of machine speed. *)
  let* result, stalls, on_resolved =
    run
      ~initial_delay:0.02
      ~f:
        (let* () = Lwt_unix.sleep 0.1 in
         Lwt.return (Ok 7))
      ()
  in
  if stalls < 1 then Tezt_core.Test.fail "a slow promise emitted no warning" ;
  (match (result, on_resolved) with
  | Ok 7, Some (Ok 7, elapsed) ->
      if elapsed < 0. then
        Tezt_core.Test.fail
          "on_resolved reported a negative elapsed: %f"
          elapsed
  | _ -> Tezt_core.Test.fail "on_resolved missing or result mismatch on success") ;
  (* 3. Same, but the promise resolves with an error: [on_resolved] still runs
     and forwards the error unchanged. The helper does not judge success vs.
     failure — that is left to the caller. *)
  let* result, _stalls, on_resolved =
    run
      ~initial_delay:0.02
      ~f:
        (let* () = Lwt_unix.sleep 0.1 in
         Lwt.return (Error "boom"))
      ()
  in
  (match (result, on_resolved) with
  | Error "boom", Some (Error "boom", _) -> ()
  | _ -> Tezt_core.Test.fail "on_resolved missing or result mismatch on failure") ;
  Lwt.return_unit
