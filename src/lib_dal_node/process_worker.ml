(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

type t = {pid : int; ic : Bytes.t Eio.Stream.t; oc : Bytes.t Eio.Stream.t}

let input_channel t = t.ic

let output_channel t = t.oc

let pid t = t.pid

(** Communication error between the main and forked process *)
type error += Process_worker_ipc_error of string

let () =
  register_error_kind
    `Permanent
    ~id:"dal.node.process_worker.ipc_error"
    ~title:"IPC error between main process and worker process"
    ~description:"IPC error between main process and worker process"
    ~pp:(fun ppf msg ->
      Format.fprintf
        ppf
        "IPC error between main process and worker process: %s"
        msg)
    Data_encoding.(obj1 (req "error" string))
    (function Process_worker_ipc_error str -> Some str | _ -> None)
    (fun str -> Process_worker_ipc_error str)

let read_message ic =
  let open Lwt_result_syntax in
  Lwt.catch
    (fun () ->
      let msg = Eio.Stream.take ic in
      return (`Message msg))
    (function
      (* On incomplete message, we let the caller decide how to handle the error,
         either retrying, ignoring, etc.*)
      | End_of_file -> return `End_of_file
      (* Other errors are fatal *)
      | exn ->
          fail (Process_worker_ipc_error "read_message" :: [error_of_exn exn]))

let write_message oc msg =
  let open Lwt_result_syntax in
  Lwt.catch
    (fun () ->
      let len = Bytes.length msg in
      let*! () = Lwt_io.write_int oc len in
      let*! () = Lwt_io.write_from_exactly oc msg 0 len in
      return `Write_ok)
    (function
      (* On incomplete message, we let the caller decide how to handle the error,
         either retrying, ignoring, etc.*)
      | End_of_file -> return `End_of_file
      (* Other errors are fatal *)
      | exn ->
          fail (Process_worker_ipc_error "write_message" :: [error_of_exn exn]))

let run f args =
  let open Lwt_result_syntax in
  let*! () = Lwt_io.flush_all () in
  let oc_parent = Eio.Stream.create 128 in
  let oc_child = Eio.Stream.create 128 in
  let ic_parent = oc_child in
  let ic_child = oc_parent in

  let () =
    Eio.Fiber.fork
      ~sw:(Tezos_base_unix.Event_loop.main_switch_exn ())
      (fun () -> f ic_child oc_child args)
  in

  return {pid = 42; ic = ic_parent; oc = oc_parent}
