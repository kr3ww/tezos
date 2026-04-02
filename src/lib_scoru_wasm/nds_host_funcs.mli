(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** NDS host functions for the WASM PVM.

    This module provides the 12 [nds_*] WASM host function implementations.
    All functions are gated to [VExperimental] and branch on [storage]:
    [None] or [Some (Irmin_only _)] returns [Nds_unavailable];
    [Some (Dual {nds; _})] dispatches through the opaque {!Nds.t} handle.

    Invariants:
    - All functions expect to be called from within an active WASM execution
      context where exactly one linear memory instance is available.
    - All functions that accept [key_offset]/[key_len] read the key directly
      from WASM linear memory using [Wasm_interp.Memory.load_bytes].
    - Tick costs are placeholder values (1 tick + I/O). Issue 7 replaces
      these with benchmarked values before production activation.
    - None of these functions depend on [Host_funcs] (host_funcs.ml) to avoid
      a dependency cycle. Error codes come from [Host_funcs_errors].

    Error codes follow the convention in [Host_funcs_errors]: negative [i32]
    or [i64] values indicate failure; non-negative values indicate success or
    byte counts. *)

open Wasm_pvm_state.Internal_state

(** [nds_registry_resize ~storage] implements the [nds_registry_resize]
    WASM host function.

    WASM signature: [(i64) -> (i32)]

    Resizes the NDS registry to hold exactly [n] databases. Returns 0 on
    success, or a negative [i32] error code on failure.

    Invariants:
    - [Irmin_only] always returns [Nds_unavailable].
    - On [Dual {nds}], delegates to [Nds.resize nds n]. *)
val nds_registry_resize :
  ?storage:pvm_storage ->
  unit ->
  Tezos_webassembly_interpreter.Host_funcs.host_func

(** [nds_registry_copy ~storage] implements the [nds_registry_copy]
    WASM host function.

    WASM signature: [(i64 i64) -> (i32)]

    Copies database at index [src] to index [dst]. Returns 0 on success, or
    a negative [i32] error code on failure.

    Invariants:
    - [Irmin_only] always returns [Nds_unavailable].
    - On [Dual {nds}], delegates to [Nds.copy_database nds ~src ~dst]. *)
val nds_registry_copy :
  ?storage:pvm_storage ->
  unit ->
  Tezos_webassembly_interpreter.Host_funcs.host_func

(** [nds_registry_move ~storage] implements the [nds_registry_move]
    WASM host function.

    WASM signature: [(i64 i64) -> (i32)]

    Moves database at index [src] to index [dst]. Returns 0 on success, or
    a negative [i32] error code on failure.

    Invariants:
    - [Irmin_only] always returns [Nds_unavailable].
    - On [Dual {nds}], delegates to [Nds.move_database nds ~src ~dst]. *)
val nds_registry_move :
  ?storage:pvm_storage ->
  unit ->
  Tezos_webassembly_interpreter.Host_funcs.host_func

(** [nds_registry_clear ~storage] implements the [nds_registry_clear]
    WASM host function.

    WASM signature: [(i64) -> (i32)]

    Clears all key-value pairs from database at index [db]. Returns 0 on
    success, or a negative [i32] error code on failure.

    Invariants:
    - [Irmin_only] always returns [Nds_unavailable].
    - On [Dual {nds}], delegates to [Nds.clear_database nds db]. *)
val nds_registry_clear :
  ?storage:pvm_storage ->
  unit ->
  Tezos_webassembly_interpreter.Host_funcs.host_func

(** [nds_registry_get_hash ~storage] implements the
    [nds_registry_get_hash] WASM host function.

    WASM signature: [(dst:i32, max_bytes:i32) -> (i32)]

    Writes the 32-byte whole-registry Merkle hash into WASM memory at [dst].
    Returns 32 on success, or a negative [i32] error code if [max_bytes < 32]
    or if the hash computation fails.

    Invariants:
    - [Irmin_only] always returns [Nds_unavailable].
    - Requires [max_bytes >= 32]; returns [Nds_output_buffer_too_small]
      otherwise.
    - On [Dual {nds}], delegates to [Nds.registry_hash nds]. *)
val nds_registry_get_hash :
  ?storage:pvm_storage ->
  unit ->
  Tezos_webassembly_interpreter.Host_funcs.host_func

(** [nds_store_exists ~storage] implements the [nds_store_exists] WASM
    host function.

    WASM signature: [(db:i64, key_offset:i32, key_len:i32) -> (i32)]

    Returns 1 if [key] exists in database [db], 0 if absent (not an error),
    or a negative [i32] error code for operational failures such as
    [Nds_database_not_found].

    Invariants:
    - [Irmin_only] always returns [Nds_unavailable].
    - The key is read from WASM linear memory at [key_offset] for [key_len]
      bytes before dispatching to [Nds.exists]. *)
val nds_store_exists :
  ?storage:pvm_storage ->
  unit ->
  Tezos_webassembly_interpreter.Host_funcs.host_func

(** [nds_store_read ~storage] implements the [nds_store_read] WASM host
    function.

    WASM signature:
    [(db:i64, key_offset:i32, key_len:i32, offset:i64, dst:i32,
      max_bytes:i32) -> (i32)]

    Reads up to [max_bytes] bytes from the value at [key] in database [db],
    starting at [offset], and writes them into WASM memory at [dst]. Returns
    the number of bytes actually written, or a negative [i32] error code.

    Invariants:
    - [Irmin_only] always returns [Nds_unavailable].
    - The key is read from WASM memory before dispatching to [Nds.read]. *)
val nds_store_read :
  ?storage:pvm_storage ->
  unit ->
  Tezos_webassembly_interpreter.Host_funcs.host_func

(** [nds_store_write ~storage] implements the [nds_store_write] WASM host
    function.

    WASM signature:
    [(db:i64, key_offset:i32, key_len:i32, offset:i64, src:i32,
      num_bytes:i32) -> (i64)]

    Writes [num_bytes] bytes from WASM memory at [src] into the value at
    [key] in database [db], starting at [offset]. Creates the key if it does
    not exist. Returns the new total value length as a non-negative [i64], or
    a negative [i64] error code on failure.

    Invariants:
    - [Irmin_only] always returns [Nds_unavailable] as a negative [i64].
    - Both key and data are read from WASM memory before dispatching to
      [Nds.write]. *)
val nds_store_write :
  ?storage:pvm_storage ->
  unit ->
  Tezos_webassembly_interpreter.Host_funcs.host_func

(** [nds_store_set ~storage] implements the [nds_store_set] WASM host
    function.

    WASM signature:
    [(db:i64, key_offset:i32, key_len:i32, src:i32, num_bytes:i32) -> (i32)]

    Replaces the entire value at [key] in database [db] with [num_bytes] bytes
    from WASM memory at [src]. Creates the key if it does not exist. Returns 0
    on success, or a negative [i32] error code on failure.

    Invariants:
    - [Irmin_only] always returns [Nds_unavailable].
    - Both key and data are read from WASM memory before dispatching to
      [Nds.set]. *)
val nds_store_set :
  ?storage:pvm_storage ->
  unit ->
  Tezos_webassembly_interpreter.Host_funcs.host_func

(** [nds_store_delete ~storage] implements the [nds_store_delete] WASM
    host function.

    WASM signature: [(db:i64, key_offset:i32, key_len:i32) -> (i32)]

    Deletes [key] from database [db]. Succeeds silently if the key does not
    exist. Returns 0 on success, or a negative [i32] error code on failure.

    Invariants:
    - [Irmin_only] always returns [Nds_unavailable].
    - The key is read from WASM memory before dispatching to [Nds.delete]. *)
val nds_store_delete :
  ?storage:pvm_storage ->
  unit ->
  Tezos_webassembly_interpreter.Host_funcs.host_func

(** [nds_store_value_size ~storage] implements the [nds_store_value_size]
    WASM host function.

    WASM signature: [(db:i64, key_offset:i32, key_len:i32) -> (i64)]

    Returns the length of the value at [key] in database [db] as a
    non-negative [i64], or a negative [i64] error code on failure.

    Invariants:
    - [Irmin_only] always returns [Nds_unavailable] as a negative [i64].
    - The key is read from WASM memory before dispatching to
      [Nds.value_length]. *)
val nds_store_value_size :
  ?storage:pvm_storage ->
  unit ->
  Tezos_webassembly_interpreter.Host_funcs.host_func

(** [nds_database_get_hash ~storage] implements the
    [nds_database_get_hash] WASM host function.

    WASM signature: [(db:i64, dst:i32, max_bytes:i32) -> (i32)]

    Writes the 32-byte Merkle hash of database [db] into WASM memory at
    [dst]. Returns 32 on success, or a negative [i32] error code if
    [max_bytes < 32] or if the hash computation fails.

    Invariants:
    - [Irmin_only] always returns [Nds_unavailable].
    - Requires [max_bytes >= 32]; returns [Nds_output_buffer_too_small]
      otherwise.
    - On [Dual {nds}], delegates to [Nds.hash nds ~db]. *)
val nds_database_get_hash :
  ?storage:pvm_storage ->
  unit ->
  Tezos_webassembly_interpreter.Host_funcs.host_func
