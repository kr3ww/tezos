(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

open Snapshot_utils

type compression = No | On_the_fly | After

module Header = struct
  type version = V0

  (* TODO: header with more information. *)
  type t = {version : version}

  let encoding =
    let open Data_encoding in
    union
      [
        case
          ~title:"evm_node.snapshot_header.v0"
          (Tag 0)
          Data_encoding.unit
          (fun {version = V0} -> Some ())
          (fun () -> {version = V0});
      ]

  let size =
    Data_encoding.Binary.fixed_length encoding
    |> WithExceptions.Option.get ~loc:__LOC__
end

let rec fresh_tmp_full_path_file_name ~root =
  let open Lwt_result_syntax in
  let n = Random.int 10000000 in
  let name = root ^ string_of_int n ^ ".tmp" in
  let*! exists = Lwt_unix.file_exists name in
  if exists then fresh_tmp_full_path_file_name ~root else Lwt.return name

let wasm_dir_name = "wasm_2_0_0"

open Snapshot_utils.Make (Header)

let export ~compression ~data_dir ~dest ~filename =
  let open Lwt_result_syntax in
  let header = Header.{version = V0} in
  let dest_file_name =
    match filename with
    | Some f -> f
    | None ->
        let suffix =
          match compression with
          | On_the_fly -> ".compressed"
          | No | After -> ".uncompressed"
        in
        (* TODO: name based on header *)
        Format.asprintf "evm-snapshot%s" suffix
  in
  let dest_file =
    match dest with
    | Some dest -> Filename.concat dest dest_file_name
    | None -> dest_file_name
  in
  let*! () = Lwt_utils_unix.create_dir (Filename.dirname dest_file) in
  let evm_state_path = Evm_context.State.store_path ~data_dir in
  let lockfile_name =
    Evm_context.State.lockfile_path ~store_path:evm_state_path
  in
  let* () =
    Format.eprintf "Acquiring EVM state lock@." ;
    Lwt_lock_file.with_lock ~when_locked:`Block ~filename:lockfile_name
    @@ fun () ->
    let evm_context_files =
      Tezos_stdlib_unix.Utils.fold_files
        evm_state_path
        (fun relative_path acc ->
          let full_path = Filename.concat evm_state_path relative_path in
          if full_path = lockfile_name then acc
          else (full_path, Filename.concat "store" relative_path) :: acc)
        []
    in
    let files = evm_context_files in

    (* Add store.sql *)
    Random.self_init () ;
    let*! output_db_file = fresh_tmp_full_path_file_name ~root:"sqlite" in
    let* () = Evm_context.vacuum ~data_dir ~output_db_file in
    let files = (output_db_file, Evm_store.sqlite_file_name) :: files in

    (* Add wasm_2_0_0 *)
    let wasm_path = Filename.concat data_dir wasm_dir_name in
    let wasm_files =
      Tezos_stdlib_unix.Utils.fold_files
        wasm_path
        (fun relative_path acc ->
          let full_path = Filename.concat wasm_path relative_path in
          (full_path, Filename.concat wasm_dir_name relative_path) :: acc)
        []
    in

    let files = List.append files wasm_files in

    let writer =
      match compression with
      | On_the_fly -> gzip_writer
      | No | After -> stdlib_writer
    in
    create stdlib_reader writer header ~files ~dest:dest_file ;

    (* Delete tmp file for store.sql *)
    let*! () = Lwt_unix.unlink output_db_file in
    return_unit
  in
  let snapshot_file =
    match compression with
    | No | On_the_fly -> dest_file
    | After -> compress ~snapshot_file:dest_file
  in
  return snapshot_file
