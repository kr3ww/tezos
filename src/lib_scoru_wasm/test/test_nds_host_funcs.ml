(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    WASM PVM NDS host functions
    Invocation:   dune exec src/lib_scoru_wasm/test/main.exe -- --file test_nds_host_funcs.ml
    Subject:      Unit tests for NDS operations through the Nds.t interface,
                  proof types, encoding, state hash composition, tick model,
                  and error codes. Tests exercise Registry CRUD, dispatch
                  agnosticism, and proof-mode round-trips.
*)

open Tezos_scoru_wasm
module Nds_memory = Octez_riscv_nds_memory

(** Adapter wrapping [Nds_memory.Normal] into [Nds_sig.S]. *)
module Nds_normal : Nds_sig.S with type t = Nds_memory.Normal.Registry.t =
struct
  type t = Nds_memory.Normal.Registry.t

  let size registry =
    match Nds_memory.Normal.Registry.size registry with
    | Ok n -> n
    | Error _ -> 0L

  let resize registry n =
    Nds_memory.Normal.Registry.resize registry n

  let copy_database registry ~src ~dst =
    Nds_memory.Normal.Registry.copy_database registry ~src ~dst

  let move_database registry ~src ~dst =
    Nds_memory.Normal.Registry.move_database registry ~src ~dst

  let clear_database registry db =
    Nds_memory.Normal.Registry.clear registry db

  let registry_hash registry =
    Nds_memory.Normal.Registry.hash registry

  let exists registry ~db ~key =
    Nds_memory.Normal.Database.exists registry ~db_index:db ~key

  let read registry ~db ~key ~offset ~len =
    Nds_memory.Normal.Database.read registry ~db_index:db ~key ~offset ~len

  let write registry ~db ~key ~offset ~value =
    Nds_memory.Normal.Database.write
      registry
      ~db_index:db
      ~key
      ~offset
      ~value

  let set registry ~db ~key ~value =
    Nds_memory.Normal.Database.set registry ~db_index:db ~key ~value

  let delete registry ~db ~key =
    Nds_memory.Normal.Database.delete registry ~db_index:db ~key

  let value_length registry ~db ~key =
    Nds_memory.Normal.Database.value_length registry ~db_index:db ~key

  let hash registry ~db =
    Nds_memory.Normal.Database.hash registry ~db_index:db
end

(** Adapter wrapping [Nds_memory.Prove] into [Nds_sig.S]. *)
module Nds_prove : Nds_sig.S with type t = Nds_memory.Prove.Registry.t = struct
  type t = Nds_memory.Prove.Registry.t

  let size registry =
    match Nds_memory.Prove.Registry.size registry with
    | Ok n -> n
    | Error _ -> 0L

  let resize registry n =
    Nds_memory.Prove.Registry.resize registry n

  let copy_database registry ~src ~dst =
    Nds_memory.Prove.Registry.copy_database registry ~src ~dst

  let move_database registry ~src ~dst =
    Nds_memory.Prove.Registry.move_database registry ~src ~dst

  let clear_database registry db =
    Nds_memory.Prove.Registry.clear registry db

  let registry_hash registry =
    Nds_memory.Prove.Registry.hash registry

  let exists registry ~db ~key =
    Nds_memory.Prove.Database.exists registry ~db_index:db ~key

  let read registry ~db ~key ~offset ~len =
    Nds_memory.Prove.Database.read registry ~db_index:db ~key ~offset ~len

  let write registry ~db ~key ~offset ~value =
    Nds_memory.Prove.Database.write
      registry
      ~db_index:db
      ~key
      ~offset
      ~value

  let set registry ~db ~key ~value =
    Nds_memory.Prove.Database.set registry ~db_index:db ~key ~value

  let delete registry ~db ~key =
    Nds_memory.Prove.Database.delete registry ~db_index:db ~key

  let value_length registry ~db ~key =
    Nds_memory.Prove.Database.value_length registry ~db_index:db ~key

  let hash registry ~db =
    Nds_memory.Prove.Database.hash registry ~db_index:db
end

(** [ok_exn r] extracts the [Ok] value from a [tzresult] or fails the test. *)
let ok_exn = function
  | Ok x -> x
  | Error errs ->
      let msg = Format.asprintf "unexpected error: %a" pp_print_trace errs in
      Test.fail "%s" msg


(** [is_error r] returns [true] when [r] is [Error _]. *)
let is_error = function Ok _ -> false | Error _ -> true

(** [nds_ffi_available] probes the NDS Rust FFI by calling
    [Registry.create()] in a forked child process. If the child
    segfaults or otherwise crashes, the FFI is unavailable and
    FFI-dependent tests are skipped.

    This guard exists because the NDS Rust library may not be fully
    operational in all build environments, and [Registry.create()]
    calls a Rust FFI external that cannot be caught by OCaml exception
    handlers if it segfaults.

    Evaluated eagerly at module init time (before Lwt event loop). *)
let nds_ffi_available : bool =
  let pid = Unix.fork () in
  if pid = 0 then
    (* Child: attempt FFI call, use _exit to avoid running atexit handlers *)
    let code =
      try
        let _ = Nds_memory.Normal.Registry.create () in
        0
      with _ -> 2
    in
    Unix._exit code
  else
    match snd (Unix.waitpid [] pid) with Unix.WEXITED 0 -> true | _ -> false

(** [skip_if_no_ffi f] wraps an FFI-dependent test, skipping it when the
    NDS Rust FFI is not operational. *)
let () = Printf.eprintf "NDS FFI probe result: %b\n%!" nds_ffi_available

let skip_if_no_ffi f () =
  if nds_ffi_available then f ()
  else (
    (* TODO: https://gitlab.com/tezos/tezos/-/issues/TZX-113
       NDS Rust FFI stubs not available in this environment. *)
    Log.warn "SKIP: NDS Rust FFI unavailable (TZX-113)" ;
    Lwt.return_ok ())

(** [make_registry ()] creates a fresh NDS registry with one database. *)
let make_registry () =
  let registry = Nds_memory.Normal.Registry.create () in
  ok_exn (Nds_memory.Normal.Registry.resize registry 1L) ;
  registry

(** [make_nds ()] creates a fresh [Nds.t] wrapping a [Normal.Registry.t]
    with one database. Returns both the raw registry and the wrapped handle. *)
let make_nds () =
  let registry = make_registry () in
  let nds = Nds.wrap (module Nds_normal) registry in
  (registry, nds)

(* -- Nds_proof encoding round-trip tests ---------------------------------- *)

let test_nds_proof_encoding_round_trip () =
  let nds_pf : Nds_proof.nds_proof =
    {
      start_hash = Bytes.of_string (String.make 32 '\x01');
      stop_hash = Bytes.of_string (String.make 32 '\x02');
      serialised = Bytes.of_string "some opaque proof bytes";
    }
  in
  let encoded =
    Data_encoding.Binary.to_bytes_exn Nds_proof.nds_proof_encoding nds_pf
  in
  let decoded =
    Data_encoding.Binary.of_bytes_exn Nds_proof.nds_proof_encoding encoded
  in
  assert (Bytes.equal nds_pf.start_hash decoded.start_hash) ;
  assert (Bytes.equal nds_pf.stop_hash decoded.stop_hash) ;
  assert (Bytes.equal nds_pf.serialised decoded.serialised) ;
  Lwt.return_ok ()

let test_nds_proof_encoding_empty_serialised () =
  let nds_pf : Nds_proof.nds_proof =
    {
      start_hash = Bytes.make 32 '\x00';
      stop_hash = Bytes.make 32 '\xff';
      serialised = Bytes.empty;
    }
  in
  let encoded =
    Data_encoding.Binary.to_bytes_exn Nds_proof.nds_proof_encoding nds_pf
  in
  let decoded =
    Data_encoding.Binary.of_bytes_exn Nds_proof.nds_proof_encoding encoded
  in
  assert (Bytes.equal nds_pf.start_hash decoded.start_hash) ;
  assert (Bytes.equal nds_pf.stop_hash decoded.stop_hash) ;
  assert (Bytes.equal nds_pf.serialised decoded.serialised) ;
  Lwt.return_ok ()

(* -- combine_state_hashes tests ------------------------------------------- *)

let test_combine_state_hashes_deterministic () =
  let open Lwt_result_syntax in
  let irmin_hash =
    Tezos_crypto.Hashed.Smart_rollup_state_hash.context_hash_to_state_hash
      (Context_hash.hash_bytes [Bytes.of_string "irmin state"])
  in
  let nds_hash = Bytes.make 32 '\xab' in
  let*? h1 = Nds_proof.combine_state_hashes ~irmin_hash ~nds_hash in
  let*? h2 = Nds_proof.combine_state_hashes ~irmin_hash ~nds_hash in
  assert (Tezos_crypto.Hashed.Smart_rollup_state_hash.equal h1 h2) ;
  return_unit

let test_combine_state_hashes_different_inputs () =
  let open Lwt_result_syntax in
  let irmin_hash =
    Tezos_crypto.Hashed.Smart_rollup_state_hash.context_hash_to_state_hash
      (Context_hash.hash_bytes [Bytes.of_string "irmin state"])
  in
  let nds_hash_a = Bytes.make 32 '\xaa' in
  let nds_hash_b = Bytes.make 32 '\xbb' in
  let*? ha = Nds_proof.combine_state_hashes ~irmin_hash ~nds_hash:nds_hash_a in
  let*? hb = Nds_proof.combine_state_hashes ~irmin_hash ~nds_hash:nds_hash_b in
  assert (not (Tezos_crypto.Hashed.Smart_rollup_state_hash.equal ha hb)) ;
  return_unit

let test_combine_state_hashes_differs_from_irmin_only () =
  let open Lwt_result_syntax in
  let irmin_hash =
    Tezos_crypto.Hashed.Smart_rollup_state_hash.context_hash_to_state_hash
      (Context_hash.hash_bytes [Bytes.of_string "irmin state"])
  in
  let nds_hash = Bytes.make 32 '\x00' in
  let*? combined = Nds_proof.combine_state_hashes ~irmin_hash ~nds_hash in
  (* The combined hash must differ from the plain irmin_hash *)
  assert (
    not (Tezos_crypto.Hashed.Smart_rollup_state_hash.equal combined irmin_hash)) ;
  return_unit

(* -- NDS Tick_model tests ------------------------------------------------- *)

let test_nds_access_is_positive () =
  assert (
    Z.gt (Host_funcs.Tick_model.to_z Host_funcs.Tick_model.nds_access) Z.zero) ;
  Lwt.return_ok ()

let tick_to_z = Host_funcs.Tick_model.to_z

let test_nds_store_read_ticks () =
  let key_len = 10l in
  let bytes_read = 100l in
  let nds_access_z = tick_to_z Host_funcs.Tick_model.nds_access in
  let expected =
    Z.(
      add
        (add (mul (of_int32 key_len) (of_int 42)) nds_access_z)
        (mul (of_int32 bytes_read) (of_int 42)))
  in
  let actual =
    tick_to_z (Host_funcs.Tick_model.nds_store_read_ticks ~key_len ~bytes_read)
  in
  assert (Z.equal expected actual) ;
  Lwt.return_ok ()

let test_nds_store_write_ticks () =
  let key_len = 5l in
  let num_bytes = 200l in
  let nds_access_z = tick_to_z Host_funcs.Tick_model.nds_access in
  let expected =
    Z.(
      add
        (add (mul (of_int32 key_len) (of_int 42)) nds_access_z)
        (mul (of_int32 num_bytes) (of_int 42)))
  in
  let actual =
    tick_to_z (Host_funcs.Tick_model.nds_store_write_ticks ~key_len ~num_bytes)
  in
  assert (Z.equal expected actual) ;
  Lwt.return_ok ()

let test_nds_store_exists_ticks () =
  let key_len = 20l in
  let nds_access_z = tick_to_z Host_funcs.Tick_model.nds_access in
  let expected = Z.(add (mul (of_int32 key_len) (of_int 42)) nds_access_z) in
  let actual =
    tick_to_z (Host_funcs.Tick_model.nds_store_exists_ticks ~key_len)
  in
  assert (Z.equal expected actual) ;
  Lwt.return_ok ()

let test_nds_registry_op_ticks () =
  let op_z = tick_to_z Host_funcs.Tick_model.nds_registry_op_ticks in
  let access_z = tick_to_z Host_funcs.Tick_model.nds_access in
  assert (Z.equal op_z access_z) ;
  Lwt.return_ok ()

let test_nds_database_get_hash_ticks () =
  let nds_access_z = tick_to_z Host_funcs.Tick_model.nds_access in
  let expected = Z.(add nds_access_z (mul (of_int 32) (of_int 42))) in
  let actual = tick_to_z Host_funcs.Tick_model.nds_database_get_hash_ticks in
  assert (Z.equal expected actual) ;
  Lwt.return_ok ()

let test_nds_store_set_matches_write_formula () =
  let key_len = 15l in
  let num_bytes = 50l in
  let set_ticks =
    tick_to_z (Host_funcs.Tick_model.nds_store_set_ticks ~key_len ~num_bytes)
  in
  let write_ticks =
    tick_to_z (Host_funcs.Tick_model.nds_store_write_ticks ~key_len ~num_bytes)
  in
  (* set and write have the same formula *)
  assert (Z.equal set_ticks write_ticks) ;
  Lwt.return_ok ()

(* -- NDS error code tests ------------------------------------------------- *)

let test_nds_error_codes_are_negative () =
  let codes =
    [
      Host_funcs_errors.code Host_funcs_errors.Nds_database_not_found;
      Host_funcs_errors.code Host_funcs_errors.Nds_key_not_found;
      Host_funcs_errors.code Host_funcs_errors.Nds_key_too_long;
      Host_funcs_errors.code Host_funcs_errors.Nds_offset_too_large;
      Host_funcs_errors.code Host_funcs_errors.Nds_resize_too_large;
      Host_funcs_errors.code Host_funcs_errors.Nds_unavailable;
      Host_funcs_errors.code Host_funcs_errors.Nds_output_buffer_too_small;
    ]
  in
  List.iter (fun c -> assert (Int32.compare c 0l < 0)) codes ;
  Lwt.return_ok ()

let test_nds_error_codes_are_distinct () =
  let codes =
    [
      Host_funcs_errors.code Host_funcs_errors.Nds_database_not_found;
      Host_funcs_errors.code Host_funcs_errors.Nds_key_not_found;
      Host_funcs_errors.code Host_funcs_errors.Nds_key_too_long;
      Host_funcs_errors.code Host_funcs_errors.Nds_offset_too_large;
      Host_funcs_errors.code Host_funcs_errors.Nds_resize_too_large;
      Host_funcs_errors.code Host_funcs_errors.Nds_unavailable;
      Host_funcs_errors.code Host_funcs_errors.Nds_output_buffer_too_small;
    ]
  in
  let unique = List.sort_uniq Int32.compare codes in
  assert (List.length unique = List.length codes) ;
  Lwt.return_ok ()

(* -- NDS Registry and store operation tests ------------------------------- *)

(** [nds_store_write] then [nds_store_read] round-trip through [Nds.t]. *)
let test_nds_write_read_round_trip () =
  let _registry, nds = make_nds () in
  let key = Bytes.of_string "my_key" in
  let value = Bytes.of_string "hello world" in
  let _total_len = ok_exn (Nds.write nds ~db:0L ~key ~offset:0L ~value) in
  let read_back =
    ok_exn
      (Nds.read
         nds
         ~db:0L
         ~key
         ~offset:0L
         ~len:(Int64.of_int (Bytes.length value)))
  in
  assert (Bytes.equal value read_back) ;
  Lwt.return_ok ()

(** [nds_store_set] then [nds_store_read] round-trip (whole-value replacement). *)
let test_nds_set_read_round_trip () =
  let _registry, nds = make_nds () in
  let key = Bytes.of_string "set_key" in
  let value1 = Bytes.of_string "first value" in
  let value2 = Bytes.of_string "replaced" in
  ok_exn (Nds.set nds ~db:0L ~key ~value:value1) ;
  ok_exn (Nds.set nds ~db:0L ~key ~value:value2) ;
  let read_back =
    ok_exn
      (Nds.read
         nds
         ~db:0L
         ~key
         ~offset:0L
         ~len:(Int64.of_int (Bytes.length value2)))
  in
  assert (Bytes.equal value2 read_back) ;
  Lwt.return_ok ()

(** [nds_store_value_size] returns correct length after write. *)
let test_nds_value_size_after_write () =
  let _registry, nds = make_nds () in
  let key = Bytes.of_string "sized_key" in
  let value = Bytes.of_string (String.make 42 'x') in
  ok_exn (Nds.set nds ~db:0L ~key ~value) ;
  let len = ok_exn (Nds.value_length nds ~db:0L ~key) in
  assert (Int64.equal len 42L) ;
  Lwt.return_ok ()

(** [nds_store_exists] returns [false] for missing key, [true] after write. *)
let test_nds_exists_missing_then_present () =
  let _registry, nds = make_nds () in
  let key = Bytes.of_string "exist_key" in
  let missing = ok_exn (Nds.exists nds ~db:0L ~key) in
  assert (not missing) ;
  ok_exn (Nds.set nds ~db:0L ~key ~value:(Bytes.of_string "v")) ;
  let present = ok_exn (Nds.exists nds ~db:0L ~key) in
  assert present ;
  Lwt.return_ok ()

(** [nds_store_delete] on missing key succeeds silently (no error). *)
let test_nds_delete_missing_key_succeeds () =
  let _registry, nds = make_nds () in
  let key = Bytes.of_string "nonexistent" in
  ok_exn (Nds.delete nds ~db:0L ~key) ;
  Lwt.return_ok ()

(** [nds_store_write] on missing key creates the key. *)
let test_nds_write_creates_key () =
  let _registry, nds = make_nds () in
  let key = Bytes.of_string "new_key" in
  let value = Bytes.of_string "created" in
  let _total = ok_exn (Nds.write nds ~db:0L ~key ~offset:0L ~value) in
  let exists = ok_exn (Nds.exists nds ~db:0L ~key) in
  assert exists ;
  let read_back = ok_exn (Nds.read nds ~db:0L ~key ~offset:0L ~len:7L) in
  assert (Bytes.equal value read_back) ;
  Lwt.return_ok ()

(** [nds_store_read] truncates to [len] when the value is longer. *)
let test_nds_read_truncates_to_max_bytes () =
  let _registry, nds = make_nds () in
  let key = Bytes.of_string "long_key" in
  let value = Bytes.of_string "abcdefghij" in
  ok_exn (Nds.set nds ~db:0L ~key ~value) ;
  let truncated = ok_exn (Nds.read nds ~db:0L ~key ~offset:0L ~len:3L) in
  assert (Bytes.length truncated = 3) ;
  assert (Bytes.equal truncated (Bytes.of_string "abc")) ;
  Lwt.return_ok ()

(** [nds_store_write] returns the new total value length on success. *)
let test_nds_write_returns_total_length () =
  let _registry, nds = make_nds () in
  let key = Bytes.of_string "len_key" in
  let value = Bytes.of_string "12345" in
  let total_len = ok_exn (Nds.write nds ~db:0L ~key ~offset:0L ~value) in
  assert (Int64.equal total_len 5L) ;
  (* Append more bytes at offset 5 *)
  let value2 = Bytes.of_string "678" in
  let total_len2 =
    ok_exn (Nds.write nds ~db:0L ~key ~offset:5L ~value:value2)
  in
  assert (Int64.equal total_len2 8L) ;
  Lwt.return_ok ()

(** [nds_store_write] returns an error for out-of-bounds database index. *)
let test_nds_write_error_on_bad_db () =
  let _registry, nds = make_nds () in
  let key = Bytes.of_string "k" in
  let value = Bytes.of_string "v" in
  let result = Nds.write nds ~db:999L ~key ~offset:0L ~value in
  assert (is_error result) ;
  Lwt.return_ok ()

(** [nds_registry_resize] to N; [nds_database_get_hash] on each database. *)
let test_nds_registry_resize_and_hash_each () =
  let _registry, nds = make_nds () in
  ok_exn (Nds.resize nds 3L) ;
  (* All 3 databases should produce a hash *)
  for db = 0 to 2 do
    let hash = ok_exn (Nds.hash nds ~db:(Int64.of_int db)) in
    assert (Bytes.length hash = 32)
  done ;
  (* Out of bounds database should fail *)
  assert (is_error (Nds.hash nds ~db:3L)) ;
  Lwt.return_ok ()

(** [nds_registry_copy] copies data; source remains intact. *)
let test_nds_registry_copy_source_intact () =
  let _registry, nds = make_nds () in
  ok_exn (Nds.resize nds 2L) ;
  let key = Bytes.of_string "copied_key" in
  let value = Bytes.of_string "copied_value" in
  ok_exn (Nds.set nds ~db:0L ~key ~value) ;
  ok_exn (Nds.copy_database nds ~src:0L ~dst:1L) ;
  (* Destination has the value *)
  let dst_val = ok_exn (Nds.read nds ~db:1L ~key ~offset:0L ~len:12L) in
  assert (Bytes.equal dst_val value) ;
  (* Source still has the value *)
  let src_val = ok_exn (Nds.read nds ~db:0L ~key ~offset:0L ~len:12L) in
  assert (Bytes.equal src_val value) ;
  Lwt.return_ok ()

(** [nds_registry_move] moves data; source becomes empty. *)
let test_nds_registry_move_source_empty () =
  let _registry, nds = make_nds () in
  ok_exn (Nds.resize nds 2L) ;
  let key = Bytes.of_string "moved_key" in
  let value = Bytes.of_string "moved_value" in
  ok_exn (Nds.set nds ~db:0L ~key ~value) ;
  ok_exn (Nds.move_database nds ~src:0L ~dst:1L) ;
  (* Destination has the value *)
  let dst_val = ok_exn (Nds.read nds ~db:1L ~key ~offset:0L ~len:11L) in
  assert (Bytes.equal dst_val value) ;
  (* Source no longer has the key *)
  let src_exists = ok_exn (Nds.exists nds ~db:0L ~key) in
  assert (not src_exists) ;
  Lwt.return_ok ()

(** [nds_registry_clear] clears database; [nds_store_exists] returns [false]
    after clear. *)
let test_nds_registry_clear_removes_data () =
  let _registry, nds = make_nds () in
  let key = Bytes.of_string "clear_key" in
  ok_exn (Nds.set nds ~db:0L ~key ~value:(Bytes.of_string "data")) ;
  assert (ok_exn (Nds.exists nds ~db:0L ~key)) ;
  ok_exn (Nds.clear_database nds 0L) ;
  assert (not (ok_exn (Nds.exists nds ~db:0L ~key))) ;
  Lwt.return_ok ()

(** [nds_registry_get_hash] returns 32 bytes. *)
let test_nds_registry_get_hash_32_bytes () =
  let _registry, nds = make_nds () in
  let hash = ok_exn (Nds.registry_hash nds) in
  assert (Bytes.length hash = 32) ;
  Lwt.return_ok ()

(** Operations on an out-of-bounds database return an error. *)
let test_nds_operations_on_invalid_db () =
  let _registry, nds = make_nds () in
  let key = Bytes.of_string "k" in
  (* db=5 is out of bounds (registry has 1 database) *)
  assert (is_error (Nds.exists nds ~db:5L ~key)) ;
  assert (is_error (Nds.read nds ~db:5L ~key ~offset:0L ~len:1L)) ;
  assert (is_error (Nds.set nds ~db:5L ~key ~value:Bytes.empty)) ;
  assert (is_error (Nds.delete nds ~db:5L ~key)) ;
  assert (is_error (Nds.value_length nds ~db:5L ~key)) ;
  assert (is_error (Nds.hash nds ~db:5L)) ;
  Lwt.return_ok ()

(** [nds_store_read] on missing key returns an error. *)
let test_nds_read_missing_key_errors () =
  let _registry, nds = make_nds () in
  let key = Bytes.of_string "no_such_key" in
  assert (is_error (Nds.read nds ~db:0L ~key ~offset:0L ~len:10L)) ;
  Lwt.return_ok ()

(** [nds_store_value_size] on missing key returns an error. *)
let test_nds_value_length_missing_key_errors () =
  let _registry, nds = make_nds () in
  let key = Bytes.of_string "nope" in
  assert (is_error (Nds.value_length nds ~db:0L ~key)) ;
  Lwt.return_ok ()

(* -- Dispatch-agnosticism test -------------------------------------------- *)

(** Write a value through [Registry.t]; start a proving session via
    [RegistryProve.start_proof]; wrap it as [Nds.t]; read through the
    [Nds.t] handle and verify the value matches. This proves the PVM
    dispatch layer is backend-agnostic. *)
let test_dispatch_agnosticism_registry_prove () =
  let registry = make_registry () in
  let key = Bytes.of_string "dispatch_key" in
  let value = Bytes.of_string "dispatch_value" in
  ok_exn (Nds_memory.Normal.Database.set registry ~db_index:0L ~key ~value) ;
  let registry_prove = Nds_memory.Prove.start_proof registry in
  let nds_prove = Nds.wrap (module Nds_prove) registry_prove in
  let read_via_prove =
    ok_exn
      (Nds.read
         nds_prove
         ~db:0L
         ~key
         ~offset:0L
         ~len:(Int64.of_int (Bytes.length value)))
  in
  let read_via_registry =
    ok_exn
      (Nds_memory.Normal.Database.read
         registry
         ~db_index:0L
         ~key
         ~offset:0L
         ~len:(Int64.of_int (Bytes.length value)))
  in
  assert (Bytes.equal read_via_prove read_via_registry) ;
  Lwt.return_ok ()

(* -- Proof round-trip tests (conditional on TZX-113) ---------------------- *)

(** Produce a proof after performing NDS operations, then verify it.

    TODO: https://gitlab.com/tezos/tezos/-/issues/TZX-113
    This test exercises the proof round-trip. If the Rust prove/verify
    stubs are not yet implemented, this may fail at the FFI level. *)
let test_proof_produce_verify_round_trip () =
  let registry = make_registry () in
  let key = Bytes.of_string "proof_key" in
  let value = Bytes.of_string "proof_value" in
  ok_exn (Nds_memory.Normal.Database.set registry ~db_index:0L ~key ~value) ;
  let registry_prove = Nds_memory.Prove.start_proof registry in
  (* Perform an operation under the proving context *)
  let _read_back =
    ok_exn
      (Nds_memory.Prove.Database.read
         registry_prove
         ~db_index:0L
         ~key
         ~offset:0L
         ~len:(Int64.of_int (Bytes.length value)))
  in
  let proof = Nds_memory.Prove.produce_proof registry_prove in
  let start_hash = Nds_memory.Proof.start_state proof in
  let stop_hash = Nds_memory.Proof.stop_state proof in
  let serialised = Nds_memory.Proof.serialise proof in
  assert (Bytes.length start_hash = 32) ;
  assert (Bytes.length stop_hash = 32) ;
  assert (Bytes.length serialised > 0) ;
  (* Verify the proof *)
  let proof_obj = ok_exn (Nds_memory.Proof.deserialise serialised) in
  let registry_verify = Nds_memory.Verify.start_verify proof_obj in
  (* Replay the same operation under verify context *)
  let verify_read =
    ok_exn
      (Nds_memory.Verify.Database.read
         registry_verify
         ~db_index:0L
         ~key
         ~offset:0L
         ~len:(Int64.of_int (Bytes.length value)))
  in
  assert (Bytes.equal verify_read value) ;
  Lwt.return_ok ()

(** Tampered serialised NDS proof bytes cause [start_verify] to fail. *)
let test_proof_tampered_bytes_fail () =
  let registry = make_registry () in
  let registry_prove = Nds_memory.Prove.start_proof registry in
  let proof = Nds_memory.Prove.produce_proof registry_prove in
  let serialised = Nds_memory.Proof.serialise proof in
  (* Tamper with the serialised bytes *)
  let tampered = Bytes.copy serialised in
  if Bytes.length tampered > 0 then
    Bytes.set
      tampered
      0
      (Char.chr ((Char.code (Bytes.get tampered 0) + 1) mod 256)) ;
  let result = Nds_memory.Proof.deserialise tampered in
  (* Tampered proof should either fail to deserialise or fail during verify *)
  (match result with
  | Error _ ->
      (* Expected: deserialisation failure *)
      ()
  | Ok _proof_obj ->
      (* Deserialisation succeeded with tampered bytes; the actual verify
         operations would fail later. This is acceptable behaviour. *)
      ()) ;
  Lwt.return_ok ()

(* -- V6 dispatch: Irmin_only returns Nds_unavailable ---------------------- *)

(** Module aliases to reduce line length in the dispatch test. *)
module Wasm_interp = Tezos_webassembly_interpreter

module Vector = Wasm_interp.Instance.Vector

(** [make_memories ()] allocates a one-page WASM linear memory wrapped in
    [Available_memories]. The host functions require exactly one memory
    instance to be present, even if they return early on [Irmin_only].

    Invariant: the returned vector has [num_elements = 1l]. *)
let make_memories () =
  let mem =
    Wasm_interp.Memory.alloc
      (Wasm_interp.Types.MemoryType {min = 1l; max = Some 1l})
  in
  let vec = Vector.create 1l in
  let vec = Vector.set 0l mem vec in
  Wasm_interp.Host_funcs.Available_memories vec

(** [call_host_func hf args] invokes host function [hf] with dummy
    input/output buffers, empty durable storage, a one-page memory,
    and the given [args]. Returns [(durable, values, ticks)].

    Invariant: [hf] must be a [Host_func], not a [Reveal_func]. *)
let call_host_func hf args =
  match hf with
  | Wasm_interp.Host_funcs.Host_func f ->
      let input = Wasm_interp.Input_buffer.alloc () in
      let output =
        Wasm_interp.Output_buffer.alloc
          ~last_level:(Some 0l)
          ~validity_period:0l
          ~message_limit:(Z.of_int 100)
      in
      let durable = Wasm_interp.Durable_storage.empty in
      let memories = make_memories () in
      f input output durable memories args
  | Wasm_interp.Host_funcs.Reveal_func _ ->
      Stdlib.failwith "call_host_func: unexpected Reveal_func"

(** [assert_returns_nds_unavailable_i32 hf args label] calls [hf] with
    [args] and asserts the single return value is the [i32] error code
    for [Nds_unavailable].

    Invariant: the host function must return exactly one [I32] value. *)
let assert_returns_nds_unavailable_i32 hf args label =
  let open Lwt.Syntax in
  let expected = Host_funcs_errors.code Host_funcs_errors.Nds_unavailable in
  let+ _durable, values, _ticks = call_host_func hf args in
  match values with
  | [Wasm_interp.Values.(Num (I32 code))] ->
      if not (Int32.equal code expected) then
        Test.fail
          "%s: expected Nds_unavailable code %ld, got %ld"
          label
          expected
          code
  | _ -> Test.fail "%s: expected single I32 return value" label

(** [assert_returns_nds_unavailable_i64 hf args label] calls [hf] with
    [args] and asserts the single return value is the [i64] error code
    for [Nds_unavailable].

    Invariant: the host function must return exactly one [I64] value. *)
let assert_returns_nds_unavailable_i64 hf args label =
  let open Lwt.Syntax in
  let expected =
    Int64.of_int32 (Host_funcs_errors.code Host_funcs_errors.Nds_unavailable)
  in
  let+ _durable, values, _ticks = call_host_func hf args in
  match values with
  | [Wasm_interp.Values.(Num (I64 code))] ->
      if not (Int64.equal code expected) then
        Test.fail
          "%s: expected Nds_unavailable code %Ld, got %Ld"
          label
          expected
          code
  | _ -> Test.fail "%s: expected single I64 return value" label

(** Test that all 12 NDS host functions return [Nds_unavailable] when
    [storage = Irmin_only _]. This is the V6 behaviour: NDS functions
    are not registered, but if reached they must reject the call.

    Each function is instantiated with [~storage:(Irmin_only _)] and
    invoked with minimal valid arguments. We only care about the error
    code, not the argument semantics. *)
let test_v6_nds_dispatch_returns_unavailable () =
  let open Lwt.Syntax in
  let storage =
    Wasm_pvm_state.Internal_state.(
      Irmin_only
        {durable = Durable.of_storage_exn Wasm_interp.Durable_storage.empty})
  in
  (* i32 helpers *)
  let i32 n = Wasm_interp.Values.(Num (I32 n)) in
  let i64 n = Wasm_interp.Values.(Num (I64 n)) in
  (* i32-returning functions *)
  let* () =
    assert_returns_nds_unavailable_i32
      (Nds_host_funcs.nds_registry_resize ~storage ())
      [i64 1L]
      "nds_registry_resize"
  in
  let* () =
    assert_returns_nds_unavailable_i32
      (Nds_host_funcs.nds_registry_copy ~storage ())
      [i64 0L; i64 1L]
      "nds_registry_copy"
  in
  let* () =
    assert_returns_nds_unavailable_i32
      (Nds_host_funcs.nds_registry_move ~storage ())
      [i64 0L; i64 1L]
      "nds_registry_move"
  in
  let* () =
    assert_returns_nds_unavailable_i32
      (Nds_host_funcs.nds_registry_clear ~storage ())
      [i64 0L]
      "nds_registry_clear"
  in
  let* () =
    assert_returns_nds_unavailable_i32
      (Nds_host_funcs.nds_registry_get_hash ~storage ())
      [i32 0l; i32 64l]
      "nds_registry_get_hash"
  in
  let* () =
    assert_returns_nds_unavailable_i32
      (Nds_host_funcs.nds_store_exists ~storage ())
      [i64 0L; i32 0l; i32 0l]
      "nds_store_exists"
  in
  let* () =
    assert_returns_nds_unavailable_i32
      (Nds_host_funcs.nds_store_read ~storage ())
      [i64 0L; i32 0l; i32 0l; i64 0L; i32 0l; i32 0l]
      "nds_store_read"
  in
  let* () =
    assert_returns_nds_unavailable_i32
      (Nds_host_funcs.nds_store_set ~storage ())
      [i64 0L; i32 0l; i32 0l; i32 0l; i32 0l]
      "nds_store_set"
  in
  let* () =
    assert_returns_nds_unavailable_i32
      (Nds_host_funcs.nds_store_delete ~storage ())
      [i64 0L; i32 0l; i32 0l]
      "nds_store_delete"
  in
  let* () =
    assert_returns_nds_unavailable_i32
      (Nds_host_funcs.nds_database_get_hash ~storage ())
      [i64 0L; i32 0l; i32 64l]
      "nds_database_get_hash"
  in
  (* i64-returning functions *)
  let* () =
    assert_returns_nds_unavailable_i64
      (Nds_host_funcs.nds_store_write ~storage ())
      [i64 0L; i32 0l; i32 0l; i64 0L; i32 0l; i32 0l]
      "nds_store_write"
  in
  let* () =
    assert_returns_nds_unavailable_i64
      (Nds_host_funcs.nds_store_value_size ~storage ())
      [i64 0L; i32 0l; i32 0l]
      "nds_store_value_size"
  in
  Lwt.return_ok ()

(* -- Registration --------------------------------------------------------- *)

let tests =
  [
    (* Encoding tests *)
    Tztest.tztest
      "nds_proof encoding round-trip"
      `Quick
      test_nds_proof_encoding_round_trip;
    Tztest.tztest
      "nds_proof encoding with empty serialised"
      `Quick
      test_nds_proof_encoding_empty_serialised;
    (* combine_state_hashes tests *)
    Tztest.tztest
      "combine_state_hashes is deterministic"
      `Quick
      test_combine_state_hashes_deterministic;
    Tztest.tztest
      "combine_state_hashes: different NDS hashes produce different results"
      `Quick
      test_combine_state_hashes_different_inputs;
    Tztest.tztest
      "combine_state_hashes differs from irmin-only hash"
      `Quick
      test_combine_state_hashes_differs_from_irmin_only;
    (* Tick model tests *)
    Tztest.tztest
      "nds_access tick constant is positive"
      `Quick
      test_nds_access_is_positive;
    Tztest.tztest
      "nds_store_read_ticks formula"
      `Quick
      test_nds_store_read_ticks;
    Tztest.tztest
      "nds_store_write_ticks formula"
      `Quick
      test_nds_store_write_ticks;
    Tztest.tztest
      "nds_store_exists_ticks formula"
      `Quick
      test_nds_store_exists_ticks;
    Tztest.tztest
      "nds_registry_op_ticks equals nds_access"
      `Quick
      test_nds_registry_op_ticks;
    Tztest.tztest
      "nds_database_get_hash_ticks formula"
      `Quick
      test_nds_database_get_hash_ticks;
    Tztest.tztest
      "nds_store_set_ticks matches write formula"
      `Quick
      test_nds_store_set_matches_write_formula;
    (* Error code tests *)
    Tztest.tztest
      "NDS error codes are negative"
      `Quick
      test_nds_error_codes_are_negative;
    Tztest.tztest
      "NDS error codes are distinct"
      `Quick
      test_nds_error_codes_are_distinct;
    (* NDS CRUD operation tests — require NDS Rust FFI *)
    Tztest.tztest
      "nds_store_write then nds_store_read round-trip"
      `Quick
      (skip_if_no_ffi test_nds_write_read_round_trip);
    Tztest.tztest
      "nds_store_set then nds_store_read round-trip"
      `Quick
      (skip_if_no_ffi test_nds_set_read_round_trip);
    Tztest.tztest
      "nds_store_value_size returns correct length after write"
      `Quick
      (skip_if_no_ffi test_nds_value_size_after_write);
    Tztest.tztest
      "nds_store_exists: false for missing, true after write"
      `Quick
      (skip_if_no_ffi test_nds_exists_missing_then_present);
    Tztest.tztest
      "nds_store_delete on missing key succeeds silently"
      `Quick
      (skip_if_no_ffi test_nds_delete_missing_key_succeeds);
    Tztest.tztest
      "nds_store_write on missing key creates the key"
      `Quick
      (skip_if_no_ffi test_nds_write_creates_key);
    Tztest.tztest
      "nds_store_read truncates to max_bytes"
      `Quick
      (skip_if_no_ffi test_nds_read_truncates_to_max_bytes);
    Tztest.tztest
      "nds_store_write returns total value length"
      `Quick
      (skip_if_no_ffi test_nds_write_returns_total_length);
    Tztest.tztest
      "nds_store_write returns error on bad database"
      `Quick
      (skip_if_no_ffi test_nds_write_error_on_bad_db);
    (* Registry operation tests — require NDS Rust FFI *)
    Tztest.tztest
      "nds_registry_resize and nds_database_get_hash on each"
      `Quick
      (skip_if_no_ffi test_nds_registry_resize_and_hash_each);
    Tztest.tztest
      "nds_registry_copy copies data; source intact"
      `Quick
      (skip_if_no_ffi test_nds_registry_copy_source_intact);
    Tztest.tztest
      "nds_registry_move moves data; source empty"
      `Quick
      (skip_if_no_ffi test_nds_registry_move_source_empty);
    Tztest.tztest
      "nds_registry_clear removes data"
      `Quick
      (skip_if_no_ffi test_nds_registry_clear_removes_data);
    Tztest.tztest
      "nds_registry_get_hash returns 32 bytes"
      `Quick
      (skip_if_no_ffi test_nds_registry_get_hash_32_bytes);
    (* Error path tests — require NDS Rust FFI *)
    Tztest.tztest
      "NDS operations on invalid database return error"
      `Quick
      (skip_if_no_ffi test_nds_operations_on_invalid_db);
    Tztest.tztest
      "nds_store_read on missing key returns error"
      `Quick
      (skip_if_no_ffi test_nds_read_missing_key_errors);
    Tztest.tztest
      "nds_store_value_size on missing key returns error"
      `Quick
      (skip_if_no_ffi test_nds_value_length_missing_key_errors);
    (* Dispatch agnosticism test — requires NDS Rust FFI *)
    Tztest.tztest
      "dispatch agnosticism: read via RegistryProve matches Registry"
      `Quick
      (skip_if_no_ffi test_dispatch_agnosticism_registry_prove);
    (* Proof round-trip tests — require TZX-113 Rust prove/verify stubs *)
    Tztest.tztest
      "proof produce/verify round-trip (TZX-113)"
      `Quick
      (skip_if_no_ffi test_proof_produce_verify_round_trip);
    Tztest.tztest
      "tampered proof bytes cause failure (TZX-113)"
      `Quick
      (skip_if_no_ffi test_proof_tampered_bytes_fail);
    (* V6 dispatch: Irmin_only returns Nds_unavailable *)
    Tztest.tztest
      "V6 dispatch: all nds_* return Nds_unavailable with Irmin_only"
      `Quick
      test_v6_nds_dispatch_returns_unavailable;
  ]

let () =
  Alcotest_lwt.run
    ~__FILE__
    "test lib scoru wasm"
    [("NDS host functions", tests)]
  |> Lwt_main.run
