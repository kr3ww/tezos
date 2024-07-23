(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

let copy_evm_state ~data_dir ~dest =
  let open Lwt_result_syntax in
  let path = Evm_context.State.store_path ~data_dir in
  let lockfile = Evm_context.State.lockfile_path ~store_path:path in
  let dest_dir = Evm_context.State.store_path ~data_dir:dest in
  let*! () = Lwt_utils_unix.create_dir dest_dir in
  Format.eprintf "Acquiring EVM state lock@." ;
  Lwt_lock_file.with_lock ~when_locked:`Block ~filename:lockfile @@ fun () ->
  let message = "Copying EVM state" in
  Utils.copy_dir
    ~progress:(message, Terminal.Color.(rgb 10 100 255))
    path
    dest_dir ;
  (* Removed copied lockfile *)
  let copied_lockfile = Evm_context.State.lockfile_path ~store_path:dest_dir in
  let*! () = Lwt_unix.unlink copied_lockfile in
  return_unit
