(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

type t = {
  input : Bytes.t Eio.Stream.t;
  output : Bytes.t Eio.Stream.t;
  worker_switch : Eio.Switch.t;
}

let input_channel t = t.input

let output_channel t = t.output

let shutdown t =
  (* Cancel the worker's dedicated switch, which will stop the worker fiber *)
  Eio.Switch.fail t.worker_switch (Failure "Process_worker.shutdown called")

let read_message ic = Eio.Stream.take ic

let write_message oc (msg : Bytes.t) = Eio.Stream.add oc msg

(* This value allows to limit the number of pending requests. If the limit is
   reached, sending messages to the process will be blocking. *)
let process_stream_limit = 1024

let run f args =
  let in_child = Eio.Stream.create process_stream_limit in
  let out_child = Eio.Stream.create process_stream_limit in
  let mgr = Eio.Stdenv.domain_mgr (Tezos_base_unix.Event_loop.env_exn ()) in
  let main_sw = Tezos_base_unix.Event_loop.main_switch_exn () in
  (* Create a promise to get the worker's dedicated switch *)
  let worker_switch_promise, worker_switch_resolver = Eio.Promise.create () in
  let (_promise : (unit, exn) result Eio.Promise.t) =
    Eio.Fiber.fork_promise ~sw:main_sw (fun () ->
        (* Create a dedicated switch for this worker that can be cancelled independently *)
        Eio.Switch.run @@ fun worker_sw ->
        (* Resolve the promise so shutdown can access this switch *)
        Eio.Promise.resolve worker_switch_resolver worker_sw ;
        (* Run the worker in a dedicated domain on this switch *)
        Eio.Domain_manager.run mgr (fun () -> f in_child out_child args))
  in
  (* Wait for the worker switch to be created before returning *)
  let worker_switch = Eio.Promise.await worker_switch_promise in
  {input = in_child; output = out_child; worker_switch}
