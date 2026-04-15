(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2026 Nomadic Labs. <contact@nomadic-labs.com>               *)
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

(** Testing
    -------
    Component:    P2p_reader / db_network_reader
    Invocation:   dune exec src/lib_shell/test/main.exe \
                  -- --file test_p2p_reader.ml
    Subject:      Regression test for the db_network_reader 32-hour stall
                  on TCP disconnect (fix: commit d31bdd72).

    This test reproduces the exact control-flow that caused the node to
    become a zombie after a TCP drop:

      1. A [conn_lost] promise resolves when the underlying TCP connection
         drops (mirroring [P2p_reader.state.conn_lost]).
      2. The worker's [read] callback blocks on [conn_lost], then returns
         immediately on every subsequent call — simulating a closed fd that
         yields an instant error on every [recv].
      3. [on_error] inspects [conn_lost]: if it is still sleeping the error
         is a protocol-level error and the worker shuts down; if [conn_lost]
         has resolved it is a TCP drop and the worker returns [`Continue].
         Crucially, no [Lwt.pause ()] is inserted before [`Continue] — this
         is the pre-fix [p2p_reader.ml] behaviour.
      4. Without the [Lwt.pause ()] added to [worker.ml]'s [`Continue] path
         by d31bdd72, [read] → [on_error] → [`Continue] → [read] → ...
         spins without ever yielding, starving [Worker.shutdown] indefinitely.

    Because scheduler starvation also prevents [Lwt_unix.sleep] from firing,
    the watchdog uses [Unix.alarm] / [SIGALRM] — an OS-level signal delivered
    regardless of the Lwt scheduler state. *)

open Tezos_base.TzPervasives

(* ------------------------------------------------------------------ *)
(* Minimal worker that mirrors [p2p_reader]'s TCP-drop [on_error] path *)
(* ------------------------------------------------------------------ *)

module Name = struct
  type t = string

  let encoding = Data_encoding.string

  let base = ["test"; "p2p_reader"; "stall"]

  let pp = Format.pp_print_string

  let equal = String.equal
end

(** The only request is [Read]: fetch the next message from the connection. *)
module Request = struct
  type ('a, 'b) t = Read : (unit, tztrace) t

  type view = View : _ t -> view

  let view : type a b. (a, b) t -> view = fun r -> View r

  let encoding =
    let open Data_encoding in
    conv (fun (View Read) -> ()) (fun () -> View Read) unit

  let pp ppf (View Read) = Format.pp_print_string ppf "Read"
end

module Types = struct
  (** [conn_lost] is resolved when the underlying TCP connection drops.
      This mirrors [P2p_reader.state.conn_lost]. *)
  type parameters = {conn_lost : unit Lwt.t}

  type state = {conn_lost : unit Lwt.t}
end

module W = Tezos_workers.Worker.MakeSingle (Name) (Request) (Types)

type error += Tcp_drop_error

let () =
  register_error_kind
    `Permanent
    ~id:"test_p2p_reader.tcp_drop_error"
    ~title:"TCP drop error (test)"
    ~description:"Simulated TCP connection drop error used in tests"
    ~pp:(fun ppf () -> Format.pp_print_string ppf "tcp_drop_error")
    Data_encoding.unit
    (function Tcp_drop_error -> Some () | _ -> None)
    (fun () -> Tcp_drop_error)

(** Build the worker handlers, closing over [conn_lost].
    [on_error] mirrors [p2p_reader.ml]'s TCP-drop branch:
    it checks whether [conn_lost] is still sleeping and returns [`Continue]
    without yielding when it is not — the pre-fix behaviour. *)
let create_handlers (type a) conn_lost () =
  (module struct
    type self = a W.t

    type launch_error = error trace

    let on_launch _w _name (params : Types.parameters) =
      Lwt_result.return Types.{conn_lost = params.conn_lost}

    let on_request : type r e. self -> (r, e) Request.t -> (r, e) result Lwt.t
        =
     fun _w Read ->
      (* Every read after [conn_lost] resolves fails instantly — closed pipe. *)
      Lwt.return (Error [Tcp_drop_error])

    let on_error : type r e.
        self ->
        Tezos_base.Worker_types.request_status ->
        (r, e) Request.t ->
        e ->
        [`Continue | `Shutdown] tzresult Lwt.t =
     fun _w _st Read _err ->
      if Lwt.is_sleeping conn_lost then
        (* Protocol error on a live connection: shut the worker down. *)
        Lwt_result.return `Shutdown
      else
        (* TCP connection already dropped.
           Pre-fix p2p_reader behaviour: return [`Continue] WITHOUT a
           [Lwt.pause ()].  Without the fix in worker.ml this causes an
           unbounded spin that starves [Worker.shutdown]. *)
        Lwt_result.return `Continue

    let on_completion _w _ _ _ = Lwt.return_unit

    let on_no_request _ = Lwt.return_unit

    let on_close _ = Lwt.return_unit
  end : W.HANDLERS
    with type self = a W.t
     and type launch_error = error trace)

(* ------------------------------------------------------------------ *)
(* Test                                                                *)
(* ------------------------------------------------------------------ *)

(** Regression test for d31bdd72.

    Simulates the exact sequence that turned the node into a zombie:
      - [conn_lost] resolves (TCP drop)
      - [read] starts returning immediately (closed fd)
      - [on_error] returns [`Continue] without yielding
      - [Worker.shutdown] must complete within 10 s

    Without the [Lwt.pause ()] on the [`Continue] path in [worker.ml],
    the loop spins without yielding and [Worker.shutdown] never runs. *)
let test_tcp_drop_shutdown () =
  let open Lwt_result_syntax in
  let conn_lost, resolve_conn_lost = Lwt.task () in
  (* [read] blocks until [conn_lost] resolves, then returns immediately on
     every subsequent call — simulating a TCP fd that was abruptly closed. *)
  let read () =
    let open Lwt_syntax in
    let* () = conn_lost in
    Lwt.return W.(Any_request (Read, {scope = None}))
  in
  let table = W.create_table (Callback read) in
  let* w =
    W.launch table "p2p_reader_stall" Types.{conn_lost} (create_handlers conn_lost ())
  in
  (* Let the worker settle into its initial [read] call. *)
  let*! () = Lwt.pause () in
  (* Arm the OS-level watchdog BEFORE resolving [conn_lost].
     The SIGALRM must be in place before the spin loop starts: once the
     scheduler is starved, code after a [Lwt.pause ()] can never run, so
     installing the alarm after the second pause would mean it is never
     reached.  SIGALRM is an OS-level signal delivered regardless of the
     Lwt scheduler state. *)
  let old_sigalrm_handler =
    Sys.signal
      Sys.sigalrm
      (Sys.Signal_handle
         (fun _ ->
           Printf.eprintf
             "\nFAIL test_tcp_drop_shutdown: Worker.shutdown timed out \
              after 10 s — TCP-drop `Continue loop starved the Lwt \
              scheduler (regression of d31bdd72)\n%!" ;
           exit 1))
  in
  ignore (Unix.alarm 10) ;
  (* Simulate the TCP drop: resolve [conn_lost].
     From this point [read] returns immediately, and [on_error] returns
     [`Continue] — the spin loop begins on the next yield. *)
  Lwt.wakeup resolve_conn_lost () ;
  (* Yield once so the spin gets a scheduling step to start. *)
  let*! () = Lwt.pause () in
  (* [Worker.shutdown] must complete before [SIGALRM] fires. *)
  let*! () = W.shutdown w in
  (* Success — cancel the alarm and restore the previous handler. *)
  ignore (Unix.alarm 0) ;
  Sys.set_signal Sys.sigalrm old_sigalrm_handler ;
  return_unit

(* ------------------------------------------------------------------ *)
(* Registration                                                        *)
(* ------------------------------------------------------------------ *)

let tests =
  ( "P2p_reader stall regression (d31bdd72)",
    [
      Tztest.tztest
        "Worker.shutdown completes after TCP drop (conn_lost + Continue spin)"
        `Slow
        test_tcp_drop_shutdown;
    ] )

let () =
  Alcotest_lwt.run ~__FILE__ "P2p_reader" [tests] |> Lwt_main.run
