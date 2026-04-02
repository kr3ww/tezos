(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** NDS host functions for the WASM PVM.

    All 12 [nds_*] host functions are gated to [VExperimental]. They branch on
    [storage]: [None] or [Some (Irmin_only _)] returns [Nds_unavailable];
    [Some (Dual {nds; _})] dispatches through the opaque {!Nds.t} handle.

    These functions do NOT use the [Aux] functor or [Durable.t]. They read keys
    and values directly from WASM linear memory using [Wasm_interp.Memory.load_bytes] and
    [Wasm_interp.Memory.store_bytes].

    [Nds_sig.S] operations are synchronous (return [tzresult], not [Lwt.t]).
    Results are wrapped in [Lwt.return] at the host function boundary.

    Tick costs are placeholder values (1 tick for NDS backend access). Issue 7
    replaces these with benchmarked values.

    This module does NOT depend on [Host_funcs] (the lib_scoru_wasm module in
    host_funcs.ml) to avoid a dependency cycle. Error codes come from
    [Host_funcs_errors] and host function constructors come from
    [Tezos_webassembly_interpreter.Host_funcs]. *)

module Wasm_interp = Tezos_webassembly_interpreter
open Wasm_interp.Instance
open Wasm_pvm_state.Internal_state

(* -- Helpers ---------------------------------------------------------------- *)

(** [retrieve_memory memories] extracts the single WASM memory instance.
    Raises [Wasm_interp.Eval.Crash] if called during init or if there is not exactly one
    memory instance. *)
let retrieve_memory memories =
  match memories with
  | Wasm_interp.Host_funcs.No_memories_during_init ->
      raise
        (Wasm_interp.Eval.Crash
           ( Wasm_interp.Source.no_region,
             "host functions must not access memory during initialisation" ))
  | Wasm_interp.Host_funcs.Available_memories memories
    when Vector.num_elements memories = 1l ->
      Vector.get 0l memories
  | Wasm_interp.Host_funcs.Available_memories _ ->
      raise
        (Wasm_interp.Eval.Crash
           ( Wasm_interp.Source.no_region,
             "caller module must have exactly 1 memory instance" ))

(** [load_bytes_from_memory mem offset len] reads [len] bytes from [mem] at
    [offset]. Returns the raw bytes as a [bytes] value.

    @raise Memory.Bounds if [offset + len] exceeds the memory bounds. *)
let load_bytes_from_memory mem offset len =
  let open Lwt.Syntax in
  let+ raw = Wasm_interp.Memory.load_bytes mem offset (Int32.to_int len) in
  Bytes.of_string raw

(** [return_error32 durable err] returns [err] as a negative [i32] error code
    with zero ticks consumed. *)
let return_error32 durable err =
  let code = Host_funcs_errors.code err in
  Lwt.return (durable, [Wasm_interp.Values.(Num (I32 code))], Z.zero)

(** [return_error64 durable err] returns [err] as a negative [i64] error code
    with zero ticks consumed. Used by functions that return [i64]. *)
let return_error64 durable err =
  let code = Int64.of_int32 (Host_funcs_errors.code err) in
  Lwt.return (durable, [Wasm_interp.Values.(Num (I64 code))], Z.zero)

(** [nds_access_ticks] is the placeholder tick cost for one NDS backend call.

    TODO https://gitlab.com/tezos/tezos/-/issues/TZX-114
    Replace with benchmarked value from Issue 8 before production activation. *)
let nds_access_ticks = Z.one

(** [ticks_per_byte] is the number of ticks per byte read/written in WASM
    memory. Matches the constant in [Tick_model]. *)
let ticks_per_byte = Z.of_int 42

(** [memory_io_ticks bytes] computes the tick cost of reading or writing
    [bytes] bytes in WASM linear memory. *)
let memory_io_ticks bytes = Z.mul (Z.of_int32 bytes) ticks_per_byte

(** [map_tztrace_to_host_error trace] converts a [tztrace] from an NDS
    operation into the corresponding [Host_funcs_errors.t] variant. *)
let map_tztrace_to_host_error (trace : tztrace) =
  match trace with
  | [Octez_riscv_nds_common.Nds_errors.Invalid_argument e] -> (
      match e with
      | Key_not_found -> Host_funcs_errors.Nds_key_not_found
      | Key_too_long -> Host_funcs_errors.Nds_key_too_long
      | Offset_too_large -> Host_funcs_errors.Nds_offset_too_large
      | Database_index_out_of_bounds ->
          Host_funcs_errors.Nds_database_not_found
      | Registry_resize_too_large -> Host_funcs_errors.Nds_resize_too_large)
  | _ -> Host_funcs_errors.Nds_database_not_found

(** [nds_result32_to_response result ~on_ok durable] maps a synchronous NDS
    result into a host function response with [i32] output.
    On [Error _], maps the error and returns zero ticks. *)
let nds_result32_to_response result ~on_ok durable =
  match result with
  | Error e -> return_error32 durable (map_tztrace_to_host_error e)
  | Ok v -> on_ok v

(* -- Registry-level host functions ----------------------------------------- *)

(** [nds_registry_resize ~storage] implements [nds_registry_resize].

    WASM signature: [(i64) -> (i32)]
    Resizes the registry to hold exactly [n] databases. Returns 0 on success or
    a negative error code on failure.

    @param storage the active durable storage backend, captured at registry build time *)
let nds_registry_resize ?storage () =
  Wasm_interp.Host_funcs.Host_func
    (fun _input_buffer _output_buffer durable memories inputs ->
      match inputs with
      | [Wasm_interp.Values.(Num (I64 n))] -> (
          let open Lwt.Syntax in
          let* _mem = retrieve_memory memories in
          match storage with
          | None | Some (Irmin_only _) ->
              return_error32 durable Host_funcs_errors.Nds_unavailable
          | Some (Dual {nds; _}) ->
              nds_result32_to_response
                (Nds.resize nds n)
                durable
                ~on_ok:(fun () ->
                  Lwt.return
                    ( durable,
                      [Wasm_interp.Values.(Num (I32 0l))],
                      nds_access_ticks )))
      | _ -> raise Host_funcs_errors.Bad_input)

(** [nds_registry_copy ~storage] implements [nds_registry_copy].

    WASM signature: [(i64 i64) -> (i32)]
    Copies database at index [src] to index [dst]. Returns 0 on success. *)
let nds_registry_copy ?storage () =
  Wasm_interp.Host_funcs.Host_func
    (fun _input_buffer _output_buffer durable memories inputs ->
      match inputs with
      | [Wasm_interp.Values.(Num (I64 src)); Wasm_interp.Values.(Num (I64 dst))]
        -> (
          let open Lwt.Syntax in
          let* _mem = retrieve_memory memories in
          match storage with
          | None | Some (Irmin_only _) ->
              return_error32 durable Host_funcs_errors.Nds_unavailable
          | Some (Dual {nds; _}) ->
              nds_result32_to_response
                (Nds.copy_database nds ~src ~dst)
                durable
                ~on_ok:(fun () ->
                  Lwt.return
                    ( durable,
                      [Wasm_interp.Values.(Num (I32 0l))],
                      nds_access_ticks )))
      | _ -> raise Host_funcs_errors.Bad_input)

(** [nds_registry_move ~storage] implements [nds_registry_move].

    WASM signature: [(i64 i64) -> (i32)]
    Moves database at index [src] to index [dst]. Returns 0 on success. *)
let nds_registry_move ?storage () =
  Wasm_interp.Host_funcs.Host_func
    (fun _input_buffer _output_buffer durable memories inputs ->
      match inputs with
      | [Wasm_interp.Values.(Num (I64 src)); Wasm_interp.Values.(Num (I64 dst))]
        -> (
          let open Lwt.Syntax in
          let* _mem = retrieve_memory memories in
          match storage with
          | None | Some (Irmin_only _) ->
              return_error32 durable Host_funcs_errors.Nds_unavailable
          | Some (Dual {nds; _}) ->
              nds_result32_to_response
                (Nds.move_database nds ~src ~dst)
                durable
                ~on_ok:(fun () ->
                  Lwt.return
                    ( durable,
                      [Wasm_interp.Values.(Num (I32 0l))],
                      nds_access_ticks )))
      | _ -> raise Host_funcs_errors.Bad_input)

(** [nds_registry_clear ~storage] implements [nds_registry_clear].

    WASM signature: [(i64) -> (i32)]
    Clears all key-value pairs from database at index [db]. Returns 0 on success. *)
let nds_registry_clear ?storage () =
  Wasm_interp.Host_funcs.Host_func
    (fun _input_buffer _output_buffer durable memories inputs ->
      match inputs with
      | [Wasm_interp.Values.(Num (I64 db))] -> (
          let open Lwt.Syntax in
          let* _mem = retrieve_memory memories in
          match storage with
          | None | Some (Irmin_only _) ->
              return_error32 durable Host_funcs_errors.Nds_unavailable
          | Some (Dual {nds; _}) ->
              nds_result32_to_response
                (Nds.clear_database nds db)
                durable
                ~on_ok:(fun () ->
                  Lwt.return
                    ( durable,
                      [Wasm_interp.Values.(Num (I32 0l))],
                      nds_access_ticks )))
      | _ -> raise Host_funcs_errors.Bad_input)

(** [nds_registry_get_hash ~storage] implements [nds_registry_get_hash].

    WASM signature: [(dst:i32, max_bytes:i32) -> (i32)]
    Writes the 32-byte whole-registry Merkle hash into WASM memory at [dst].
    Returns 32 on success, or a negative error code if [max_bytes < 32]. *)
let nds_registry_get_hash ?storage () =
  Wasm_interp.Host_funcs.Host_func
    (fun _input_buffer _output_buffer durable memories inputs ->
      match inputs with
      | [
       Wasm_interp.Values.(Num (I32 dst));
       Wasm_interp.Values.(Num (I32 max_bytes));
      ] -> (
          let open Lwt.Syntax in
          let* mem = retrieve_memory memories in
          if Int32.compare max_bytes 32l < 0 then
            return_error32 durable Host_funcs_errors.Nds_output_buffer_too_small
          else
            match storage with
            | None | Some (Irmin_only _) ->
                return_error32 durable Host_funcs_errors.Nds_unavailable
            | Some (Dual {nds; _}) -> (
                match Nds.registry_hash nds with
                | Error e -> return_error32 durable (map_tztrace_to_host_error e)
                | Ok hash ->
                    let ticks = Z.add nds_access_ticks (memory_io_ticks 32l) in
                    let+ () =
                      Wasm_interp.Memory.store_bytes
                        mem
                        dst
                        (Bytes.to_string hash)
                    in
                    (durable, [Wasm_interp.Values.(Num (I32 32l))], ticks)))
      | _ -> raise Host_funcs_errors.Bad_input)

(* -- Per-database host functions ------------------------------------------- *)

(** [nds_store_exists ~storage] implements [nds_store_exists].

    WASM signature: [(db:i64, key_offset:i32, key_len:i32) -> (i32)]
    Returns 1 if key exists, 0 if not found (not an error), or a negative error
    code for operational failures (e.g. [Nds_database_not_found]). *)
let nds_store_exists ?storage () =
  Wasm_interp.Host_funcs.Host_func
    (fun _input_buffer _output_buffer durable memories inputs ->
      match inputs with
      | [
       Wasm_interp.Values.(Num (I64 db));
       Wasm_interp.Values.(Num (I32 key_offset));
       Wasm_interp.Values.(Num (I32 key_len));
      ] -> (
          let open Lwt.Syntax in
          let* mem = retrieve_memory memories in
          let ticks = Z.add (memory_io_ticks key_len) nds_access_ticks in
          match storage with
          | None | Some (Irmin_only _) ->
              return_error32 durable Host_funcs_errors.Nds_unavailable
          | Some (Dual {nds; _}) -> (
              let+ key = load_bytes_from_memory mem key_offset key_len in
              match Nds.exists nds ~db ~key with
              | Error e ->
                  let code = Host_funcs_errors.code (map_tztrace_to_host_error e) in
                  (durable, [Wasm_interp.Values.(Num (I32 code))], Z.zero)
              | Ok true -> (durable, [Wasm_interp.Values.(Num (I32 1l))], ticks)
              | Ok false -> (durable, [Wasm_interp.Values.(Num (I32 0l))], ticks)
              ))
      | _ -> raise Host_funcs_errors.Bad_input)

(** [nds_store_read ~storage] implements [nds_store_read].

    WASM signature:
    [(db:i64, key_offset:i32, key_len:i32, offset:i64, dst:i32, max_bytes:i32) -> (i32)]
    Reads up to [max_bytes] bytes from the value at [key] in database [db],
    starting at [offset], and writes them into WASM memory at [dst]. Returns
    the number of bytes actually written, or a negative error code. *)
let nds_store_read ?storage () =
  Wasm_interp.Host_funcs.Host_func
    (fun _input_buffer _output_buffer durable memories inputs ->
      match inputs with
      | [
       Wasm_interp.Values.(Num (I64 db));
       Wasm_interp.Values.(Num (I32 key_offset));
       Wasm_interp.Values.(Num (I32 key_len));
       Wasm_interp.Values.(Num (I64 offset));
       Wasm_interp.Values.(Num (I32 dst));
       Wasm_interp.Values.(Num (I32 max_bytes));
      ] -> (
          let open Lwt.Syntax in
          let* mem = retrieve_memory memories in
          match storage with
          | None | Some (Irmin_only _) ->
              return_error32 durable Host_funcs_errors.Nds_unavailable
          | Some (Dual {nds; _}) -> (
              let* key = load_bytes_from_memory mem key_offset key_len in
              let len = Int64.of_int32 max_bytes in
              match Nds.read nds ~db ~key ~offset ~len with
              | Error e -> return_error32 durable (map_tztrace_to_host_error e)
              | Ok data ->
                  let bytes_read = Int32.of_int (Bytes.length data) in
                  let ticks =
                    Z.add
                      (Z.add (memory_io_ticks key_len) nds_access_ticks)
                      (memory_io_ticks bytes_read)
                  in
                  let+ () =
                    Wasm_interp.Memory.store_bytes
                      mem
                      dst
                      (Bytes.to_string data)
                  in
                  (durable, [Wasm_interp.Values.(Num (I32 bytes_read))], ticks))
          )
      | _ -> raise Host_funcs_errors.Bad_input)

(** [nds_store_write ~storage] implements [nds_store_write].

    WASM signature:
    [(db:i64, key_offset:i32, key_len:i32, offset:i64, src:i32, num_bytes:i32) -> (i64)]
    Writes [num_bytes] bytes from WASM memory at [src] into the value at [key]
    in database [db], starting at [offset]. Creates the key if it does not
    exist. Returns the new total value length as a non-negative [i64], or a
    negative [i64] error code on failure. *)
let nds_store_write ?storage () =
  Wasm_interp.Host_funcs.Host_func
    (fun _input_buffer _output_buffer durable memories inputs ->
      match inputs with
      | [
       Wasm_interp.Values.(Num (I64 db));
       Wasm_interp.Values.(Num (I32 key_offset));
       Wasm_interp.Values.(Num (I32 key_len));
       Wasm_interp.Values.(Num (I64 offset));
       Wasm_interp.Values.(Num (I32 src));
       Wasm_interp.Values.(Num (I32 num_bytes));
      ] -> (
          let open Lwt.Syntax in
          let* mem = retrieve_memory memories in
          match storage with
          | None | Some (Irmin_only _) ->
              return_error64 durable Host_funcs_errors.Nds_unavailable
          | Some (Dual {nds; _}) -> (
              let* key = load_bytes_from_memory mem key_offset key_len in
              let+ data = load_bytes_from_memory mem src num_bytes in
              match Nds.write nds ~db ~key ~offset ~value:data with
              | Error e ->
                  let code =
                    Int64.of_int32 (Host_funcs_errors.code (map_tztrace_to_host_error e))
                  in
                  (durable, [Wasm_interp.Values.(Num (I64 code))], Z.zero)
              | Ok total_len ->
                  let ticks =
                    Z.add
                      (Z.add (memory_io_ticks key_len) nds_access_ticks)
                      (memory_io_ticks num_bytes)
                  in
                  (durable, [Wasm_interp.Values.(Num (I64 total_len))], ticks)))
      | _ -> raise Host_funcs_errors.Bad_input)

(** [nds_store_set ~storage] implements [nds_store_set].

    WASM signature:
    [(db:i64, key_offset:i32, key_len:i32, src:i32, num_bytes:i32) -> (i32)]
    Replaces the entire value at [key] in database [db] with [num_bytes] bytes
    from WASM memory at [src]. Creates the key if it does not exist. Returns 0
    on success or a negative error code. *)
let nds_store_set ?storage () =
  Wasm_interp.Host_funcs.Host_func
    (fun _input_buffer _output_buffer durable memories inputs ->
      match inputs with
      | [
       Wasm_interp.Values.(Num (I64 db));
       Wasm_interp.Values.(Num (I32 key_offset));
       Wasm_interp.Values.(Num (I32 key_len));
       Wasm_interp.Values.(Num (I32 src));
       Wasm_interp.Values.(Num (I32 num_bytes));
      ] -> (
          let open Lwt.Syntax in
          let* mem = retrieve_memory memories in
          match storage with
          | None | Some (Irmin_only _) ->
              return_error32 durable Host_funcs_errors.Nds_unavailable
          | Some (Dual {nds; _}) -> (
              let* key = load_bytes_from_memory mem key_offset key_len in
              let+ data = load_bytes_from_memory mem src num_bytes in
              match Nds.set nds ~db ~key ~value:data with
              | Error e ->
                  let code = Host_funcs_errors.code (map_tztrace_to_host_error e) in
                  (durable, [Wasm_interp.Values.(Num (I32 code))], Z.zero)
              | Ok () ->
                  let ticks =
                    Z.add
                      (Z.add (memory_io_ticks key_len) nds_access_ticks)
                      (memory_io_ticks num_bytes)
                  in
                  (durable, [Wasm_interp.Values.(Num (I32 0l))], ticks)))
      | _ -> raise Host_funcs_errors.Bad_input)

(** [nds_store_delete ~storage] implements [nds_store_delete].

    WASM signature: [(db:i64, key_offset:i32, key_len:i32) -> (i32)]
    Deletes [key] from database [db]. Succeeds silently if the key does not
    exist. Returns 0 on success or a negative error code. *)
let nds_store_delete ?storage () =
  Wasm_interp.Host_funcs.Host_func
    (fun _input_buffer _output_buffer durable memories inputs ->
      match inputs with
      | [
       Wasm_interp.Values.(Num (I64 db));
       Wasm_interp.Values.(Num (I32 key_offset));
       Wasm_interp.Values.(Num (I32 key_len));
      ] -> (
          let open Lwt.Syntax in
          let* mem = retrieve_memory memories in
          match storage with
          | None | Some (Irmin_only _) ->
              return_error32 durable Host_funcs_errors.Nds_unavailable
          | Some (Dual {nds; _}) -> (
              let+ key = load_bytes_from_memory mem key_offset key_len in
              let ticks = Z.add (memory_io_ticks key_len) nds_access_ticks in
              match Nds.delete nds ~db ~key with
              | Error e ->
                  let code = Host_funcs_errors.code (map_tztrace_to_host_error e) in
                  (durable, [Wasm_interp.Values.(Num (I32 code))], Z.zero)
              | Ok () -> (durable, [Wasm_interp.Values.(Num (I32 0l))], ticks)))
      | _ -> raise Host_funcs_errors.Bad_input)

(** [nds_store_value_size ~storage] implements [nds_store_value_size].

    WASM signature: [(db:i64, key_offset:i32, key_len:i32) -> (i64)]
    Returns the length of the value at [key] in database [db] as a
    non-negative [i64], or a negative [i64] error code on failure. *)
let nds_store_value_size ?storage () =
  Wasm_interp.Host_funcs.Host_func
    (fun _input_buffer _output_buffer durable memories inputs ->
      match inputs with
      | [
       Wasm_interp.Values.(Num (I64 db));
       Wasm_interp.Values.(Num (I32 key_offset));
       Wasm_interp.Values.(Num (I32 key_len));
      ] -> (
          let open Lwt.Syntax in
          let* mem = retrieve_memory memories in
          match storage with
          | None | Some (Irmin_only _) ->
              return_error64 durable Host_funcs_errors.Nds_unavailable
          | Some (Dual {nds; _}) -> (
              let+ key = load_bytes_from_memory mem key_offset key_len in
              let ticks = Z.add (memory_io_ticks key_len) nds_access_ticks in
              match Nds.value_length nds ~db ~key with
              | Error e ->
                  let code =
                    Int64.of_int32 (Host_funcs_errors.code (map_tztrace_to_host_error e))
                  in
                  (durable, [Wasm_interp.Values.(Num (I64 code))], Z.zero)
              | Ok len -> (durable, [Wasm_interp.Values.(Num (I64 len))], ticks)
              ))
      | _ -> raise Host_funcs_errors.Bad_input)

(** [nds_database_get_hash ~storage] implements [nds_database_get_hash].

    WASM signature: [(db:i64, dst:i32, max_bytes:i32) -> (i32)]
    Writes the 32-byte Merkle hash of database [db] into WASM memory at [dst].
    Returns 32 on success, or a negative error code if [max_bytes < 32]. *)
let nds_database_get_hash ?storage () =
  Wasm_interp.Host_funcs.Host_func
    (fun _input_buffer _output_buffer durable memories inputs ->
      match inputs with
      | [
       Wasm_interp.Values.(Num (I64 db));
       Wasm_interp.Values.(Num (I32 dst));
       Wasm_interp.Values.(Num (I32 max_bytes));
      ] -> (
          let open Lwt.Syntax in
          let* mem = retrieve_memory memories in
          if Int32.compare max_bytes 32l < 0 then
            return_error32 durable Host_funcs_errors.Nds_output_buffer_too_small
          else
            match storage with
            | None | Some (Irmin_only _) ->
                return_error32 durable Host_funcs_errors.Nds_unavailable
            | Some (Dual {nds; _}) -> (
                match Nds.hash nds ~db with
                | Error e -> return_error32 durable (map_tztrace_to_host_error e)
                | Ok hash ->
                    let ticks = Z.add nds_access_ticks (memory_io_ticks 32l) in
                    let+ () =
                      Wasm_interp.Memory.store_bytes
                        mem
                        dst
                        (Bytes.to_string hash)
                    in
                    (durable, [Wasm_interp.Values.(Num (I32 32l))], ticks)))
      | _ -> raise Host_funcs_errors.Bad_input)
