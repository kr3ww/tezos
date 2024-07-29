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

type error += Data_dir_populated of string

let () =
  register_error_kind
    `Permanent
    ~id:"evm_data_dir_populated"
    ~title:"Data dir already populated"
    ~description:"Raise an error when the data dir is already populated"
    ~pp:(fun ppf path ->
      Format.fprintf ppf "The dir %s is already populated" path)
    Data_encoding.(obj1 (req "data_dir_already_populated" string))
    (function Data_dir_populated path -> Some path | _ -> None)
    (fun path -> Data_dir_populated path)

(* Magic bytes for gzip files is 1f8b. *)
let is_compressed_snapshot snapshot_file =
  let ic = open_in snapshot_file in
  try
    let ok = input_byte ic = 0x1f && input_byte ic = 0x8b in
    close_in ic ;
    ok
  with
  | End_of_file ->
      close_in ic ;
      false
  | e ->
      close_in ic ;
      raise e

let check_data_dir_unpopulated ~data_dir =
  let open Lwt_result_syntax in
  let wasm_dir = Filename.concat data_dir wasm_dir_name in
  let store_file = Filename.concat data_dir Evm_store.sqlite_file_name in
  let state_dir = Evm_context.State.store_path ~data_dir in

  let*! wasm_exists = Lwt_utils_unix.dir_exists wasm_dir in
  let*! store_exists = Lwt_unix.file_exists store_file in
  let*! state_exists = Lwt_utils_unix.dir_exists state_dir in

  let exists = store_exists || wasm_exists || state_exists in
  Lwt.return exists

type error += Bad_header_version_snapshot

let check_header (header : Header.t) : unit tzresult Lwt.t =
  (* Add here the checks of the header*)
  let l = [(header.version == Header.V0, Bad_header_version_snapshot)] in

  let trace_error =
    List.fold_left
      (fun acc (check, error) -> if check then acc else error :: acc)
      []
      l
  in
  if List.length trace_error == 0 then Lwt.return_ok ()
  else Lwt.return_error trace_error

let import ~data_dir ~snapshot_file =
  let open Lwt_result_syntax in
  let*! populated = check_data_dir_unpopulated ~data_dir in
  let*? () = error_when populated (Data_dir_populated data_dir) in
  (* take lock *)
  let*! () = Lwt_utils_unix.create_dir data_dir in
  let writer = stdlib_writer in

  let reader =
    if is_compressed_snapshot snapshot_file then gzip_reader else stdlib_reader
  in

  let* _snapshot_header, () =
    extract reader writer check_header ~snapshot_file ~dest:data_dir
  in

  Lwt.return_ok ()
