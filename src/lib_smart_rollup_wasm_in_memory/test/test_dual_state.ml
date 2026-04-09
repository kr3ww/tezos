(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Lib_smart_rollup_wasm_in_memory dual state
    Invocation:   dune exec src/lib_smart_rollup_wasm_in_memory/test/main.exe \
                    -- --file test_dual_state.ml
    Subject:      Tests for Dual_state_in_memory and Dual_wasm_pvm_in_memory
*)

open Tezos_scoru_wasm
open Tztest

module Dual = Tezos_smart_rollup_wasm_in_memory.Dual_wasm_pvm_in_memory

module Dual_state = Tezos_smart_rollup_wasm_in_memory.Dual_state_in_memory

let noop_module =
  {|
  (module
    (memory 1)
    (export "mem"(memory 0))
    (func (export "kernel_run")
      nop))
|}

let wat2wasm = Wasm_utils_functor.wat2wasm

(** Create a dual initial state from a WAT module. *)
let dual_initial_state ~version code =
  let open Lwt.Syntax in
  let state = Dual_state.empty_state () in
  let* state = Dual.initial_state version state in
  let* boot_sector = wat2wasm code in
  let* state =
    Dual.install_boot_sector
      ~ticks_per_snapshot:(Z.of_int64 100_000L)
      ~outbox_validity_period:10l
      ~outbox_message_limit:(Z.of_int32 100l)
      boot_sector
      state
  in
  Dual.Internal_for_tests.set_maximum_reboots_per_input
    Constants.maximum_reboots_per_input
    state

(** Eval the dual PVM until it requests input. *)
let dual_eval_until_input_requested state =
  let open Lwt.Syntax in
  let* info = Dual.get_info state in
  match info.input_request with
  | Wasm_pvm_state.No_input_required ->
      let+ state, _ =
        Dual.compute_step_many
          ~wasm_entrypoint:Constants.wasm_entrypoint
          ~max_steps:Int64.max_int
          state
      in
      state
  | Wasm_pvm_state.Input_required | Wasm_pvm_state.Reveal_required _ ->
      Lwt.return state

(* --- Irmin-only helpers for the failure test --- *)

module Irmin_utils =
  Wasm_utils_functor.Make
    (Tezos_tree_encoding.Encodings_util.Make
       (Tezos_context_memory.Context_binary))
       (Wasm_pvm.Make_machine (Tezos_smart_rollup_wasm_in_memory.State_in_memory))
    (Wasm_pvm.Make_machine (Tezos_smart_rollup_wasm_in_memory.State_in_memory))

(* ===== Tests ===== *)

(** Verify that [Dual_state_in_memory.Encoding_runner.decode_storage] produces
    [Augmentable_irmin] storage from a fresh tree (no VExperimental flag). *)
let test_decode_storage_produces_augmentable_irmin () =
  let open Lwt_syntax in
  let irmin, riscv = Dual_state.empty_state () in
  let* storage = Dual_state.Encoding_runner.decode_storage (irmin, riscv) in
  (match storage with
  | Wasm_pvm_state.Internal_state.Augmentable_irmin _ -> ()
  | Wasm_pvm_state.Internal_state.Irmin_only _ ->
      Stdlib.failwith
        "Expected Augmentable_irmin storage from \
         Dual_state_in_memory.decode_storage"
  | Wasm_pvm_state.Internal_state.Dual _ ->
      Stdlib.failwith
        "Expected Augmentable_irmin storage but got Dual from \
         Dual_state_in_memory.decode_storage") ;
  Lwt_result_syntax.return_unit

(** Verify that [State_in_memory.Encoding_runner.decode_storage] produces
    [Irmin_only] storage. *)
let test_decode_storage_produces_irmin_only () =
  let open Lwt_syntax in
  let state =
    Tezos_smart_rollup_wasm_in_memory.State_in_memory.empty_state ()
  in
  let* storage =
    Tezos_smart_rollup_wasm_in_memory.State_in_memory.Encoding_runner
    .decode_storage
      state
  in
  (match storage with
  | Wasm_pvm_state.Internal_state.Irmin_only _ -> ()
  | Wasm_pvm_state.Internal_state.Augmentable_irmin _
  | Wasm_pvm_state.Internal_state.Dual _ ->
      Stdlib.failwith
        "Expected Irmin_only storage from State_in_memory.decode_storage") ;
  Lwt_result_syntax.return_unit

(** Verify that [Dual_state_in_memory.Encoding_runner.decode] produces a
    full [pvm_state] with [Augmentable_irmin] storage after a proper PVM
    initialisation (no VExperimental flag). *)
let test_decode_produces_augmentable_irmin_pvm_state () =
  let open Lwt_syntax in
  let* state = dual_initial_state ~version:V6 noop_module in
  let* pvm_state = Dual_state.Encoding_runner.decode state in
  (match pvm_state.storage with
  | Wasm_pvm_state.Internal_state.Augmentable_irmin _ -> ()
  | Wasm_pvm_state.Internal_state.Irmin_only _ ->
      Stdlib.failwith "Expected Augmentable_irmin storage in decoded pvm_state"
  | Wasm_pvm_state.Internal_state.Dual _ ->
      Stdlib.failwith
        "Expected Augmentable_irmin storage but got Dual in decoded pvm_state") ;
  Lwt_result_syntax.return_unit

(** Verify that a round trip through encode/decode preserves the version
    and produces Augmentable_irmin storage each time (no migration
    applied). *)
let test_dual_state_round_trip () =
  let open Lwt_syntax in
  let* state = dual_initial_state ~version:V6 noop_module in
  let* version = Dual.get_wasm_version state in
  assert (version = V6) ;
  (* Decode, check Augmentable_irmin storage, encode back, decode again *)
  let* pvm_state = Dual_state.Encoding_runner.decode state in
  (match pvm_state.storage with
  | Wasm_pvm_state.Internal_state.Augmentable_irmin _ -> ()
  | _ -> Stdlib.failwith "Expected Augmentable_irmin storage after first decode") ;
  let* state' = Dual_state.Encoding_runner.encode pvm_state state in
  let* pvm_state' = Dual_state.Encoding_runner.decode state' in
  (match pvm_state'.storage with
  | Wasm_pvm_state.Internal_state.Augmentable_irmin _ -> ()
  | _ -> Stdlib.failwith "Expected Augmentable_irmin storage after round trip") ;
  let* version' = Dual.get_wasm_version state' in
  assert (version' = V6) ;
  Lwt_result_syntax.return_unit

(** VExperimental migration succeeds with Augmentable_irmin storage (via
    [Dual_wasm_pvm_in_memory]): the nds_activated flag is written to the
    durable storage and storage transitions to Dual. *)
let test_vexperimental_migration_with_augmentable_irmin () =
  let open Lwt_syntax in
  let* state = dual_initial_state ~version:V6 noop_module in
  let* state = dual_eval_until_input_requested state in
  let* version = Dual.get_wasm_version state in
  assert (version = V6) ;
  (* Use Unsafe.set_pvm_version to activate VExperimental — this is
     the rollup node's unsafe patch mechanism. *)
  let* state = Dual.Unsafe.set_pvm_version ~version:VExperimental state in
  let* version = Dual.get_wasm_version state in
  assert (version = Wasm_pvm_state.VExperimental) ;
  (* Check the nds_activated flag is present in the durable storage
     and that storage has transitioned to Dual *)
  let* pvm_state = Dual_state.Encoding_runner.decode state in
  (match pvm_state.storage with
  | Wasm_pvm_state.Internal_state.Dual _ -> ()
  | _ -> Stdlib.failwith "Expected Dual storage after VExperimental migration") ;
  let durable = Wasm_pvm_state.Internal_state.durable_of pvm_state.storage in
  let* has_nds_flag = Durable.find_value durable Constants.nds_activated_key in
  assert (Option.is_some has_nds_flag) ;
  Lwt_result_syntax.return_unit

(** VExperimental migration fails with Irmin_only storage:
    [set_pvm_version] raises [Invalid_argument] because [apply_migration]
    fails hard for [Irmin_only]. *)
let test_vexperimental_migration_fails_with_irmin_only () =
  let open Lwt_syntax in
  let* tree = Irmin_utils.initial_state ~version:V6 noop_module in
  let* tree = Irmin_utils.eval_until_input_requested tree in
  (* set_pvm_version with VExperimental on Irmin_only should fail *)
  let* raised =
    Lwt.catch
      (fun () ->
        let* _tree =
          Irmin_utils.Wasm.Unsafe.set_pvm_version ~version:VExperimental tree
        in
        return false)
      (function Invalid_argument _ -> return true | exn -> Lwt.reraise exn)
  in
  assert raised ;
  Lwt_result_syntax.return_unit

(** Verify that before VExperimental activation, [Dual_state_in_memory]
    and [State_in_memory] produce identical state hashes for the same
    initial state. *)
let test_augmentable_irmin_hash_equals_irmin_only () =
  let open Lwt_syntax in
  let module Irmin_pvm =
    Tezos_scoru_wasm.Wasm_pvm.Make_pvm_machine
      (Tezos_smart_rollup_wasm_in_memory.State_in_memory) in
  let irmin_state =
    Tezos_smart_rollup_wasm_in_memory.State_in_memory.empty_state ()
  in
  let* irmin_state = Irmin_pvm.initial_state V6 irmin_state in
  let* boot_sector = wat2wasm noop_module in
  let* irmin_state =
    Irmin_pvm.install_boot_sector
      ~ticks_per_snapshot:(Z.of_int64 100_000L)
      ~outbox_validity_period:10l
      ~outbox_message_limit:(Z.of_int32 100l)
      boot_sector
      irmin_state
  in
  let* dual_state = dual_initial_state ~version:V6 noop_module in
  let* irmin_hash =
    Tezos_smart_rollup_wasm_in_memory.State_in_memory.state_hash irmin_state
  in
  let* dual_hash = Dual_state.state_hash dual_state in
  assert (irmin_hash = dual_hash) ;
  Lwt_result_syntax.return_unit

(** Verify that after applying VExperimental migration, re-decoding
    produces [Dual] storage. *)
let test_decode_after_vexperimental_produces_dual () =
  let open Lwt_syntax in
  let* state = dual_initial_state ~version:V6 noop_module in
  let* state = dual_eval_until_input_requested state in
  (* Apply VExperimental migration *)
  let* state = Dual.Unsafe.set_pvm_version ~version:VExperimental state in
  (* Re-decode and check that storage is Dual *)
  let* pvm_state = Dual_state.Encoding_runner.decode state in
  (match pvm_state.storage with
  | Wasm_pvm_state.Internal_state.Dual _ -> ()
  | Wasm_pvm_state.Internal_state.Augmentable_irmin _ ->
      Stdlib.failwith
        "Expected Dual storage after VExperimental migration, got \
         Augmentable_irmin"
  | Wasm_pvm_state.Internal_state.Irmin_only _ ->
      Stdlib.failwith
        "Expected Dual storage after VExperimental migration, got Irmin_only") ;
  Lwt_result_syntax.return_unit

(** Verify that [apply_migration VExperimental] fails on storage that
    is already [Dual] — the migration must not be applied twice. *)
let test_migration_fails_on_dual () =
  let open Lwt_syntax in
  let* state = dual_initial_state ~version:V6 noop_module in
  let* state = dual_eval_until_input_requested state in
  (* First migration: Augmentable_irmin -> Dual *)
  let* state = Dual.Unsafe.set_pvm_version ~version:VExperimental state in
  (* Second migration attempt should fail *)
  let* raised =
    Lwt.catch
      (fun () ->
        let* _state =
          Dual.Unsafe.set_pvm_version ~version:VExperimental state
        in
        return false)
      (function Invalid_argument _ -> return true | exn -> Lwt.reraise exn)
  in
  assert raised ;
  Lwt_result_syntax.return_unit

let tests =
  [
    tztest
      "decode_storage produces Augmentable_irmin storage"
      `Quick
      test_decode_storage_produces_augmentable_irmin;
    tztest
      "decode_storage produces Irmin_only storage"
      `Quick
      test_decode_storage_produces_irmin_only;
    tztest
      "decode produces Augmentable_irmin pvm_state"
      `Quick
      test_decode_produces_augmentable_irmin_pvm_state;
    tztest
      "dual state round trip preserves version"
      `Quick
      test_dual_state_round_trip;
    tztest
      "Augmentable_irmin hash equals Irmin_only hash"
      `Quick
      test_augmentable_irmin_hash_equals_irmin_only;
    tztest
      "VExperimental migration succeeds with Augmentable_irmin storage"
      `Quick
      test_vexperimental_migration_with_augmentable_irmin;
    tztest
      "decode after VExperimental produces Dual"
      `Quick
      test_decode_after_vexperimental_produces_dual;
    tztest
      "VExperimental migration fails with Irmin_only storage"
      `Quick
      test_vexperimental_migration_fails_with_irmin_only;
    tztest
      "VExperimental migration fails on already-Dual storage"
      `Quick
      test_migration_fails_on_dual;
  ]

let () =
  Alcotest_lwt.run
    ~__FILE__
    "test lib smart rollup wasm in memory"
    [("Dual state", tests)]
  |> Lwt_main.run
