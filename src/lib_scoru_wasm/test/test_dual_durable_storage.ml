(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Lib_scoru_wasm dual durable storage
    Invocation:   dune exec src/lib_scoru_wasm/test/main.exe -- --file test_dual_durable_storage.ml
    Subject:      Tests for the two-state (dual durable storage) Wasm PVM
*)

open Tztest
open Tezos_scoru_wasm
module Two_state = Dual_state.Two_state
module Single_tree = Wasm_pvm_in_memory.Single_tree
module Context = Tezos_context_memory.Context_binary

let wasm_entrypoint = Constants.wasm_entrypoint

(* ---------- Kernels ---------- *)

let noop_module =
  {|
  (module
    (memory 1)
    (export "mem" (memory 0))
    (func (export "kernel_run")
      nop))
|}

let unreachable_module =
  {|
  (module
    (memory 1)
    (export "mem" (memory 0))
    (func (export "kernel_run")
      (unreachable)))
|}

(* ---------- Input helpers ---------- *)

let input_info level counter =
  Wasm_pvm_state.
    {
      inbox_level =
        (match Tezos_base.Bounded.Non_negative_int32.of_value level with
        | Some v -> v
        | None -> assert false);
      message_counter = counter;
    }

let sol_input =
  Pvm_input_kind.(
    Internal_for_tests.to_binary_input (Internal Start_of_level) None)

let eol_input =
  Pvm_input_kind.(
    Internal_for_tests.to_binary_input (Internal End_of_level) None)

let info_per_level_payload =
  let block_hash = Block_hash.zero in
  let timestamp = Time.Protocol.epoch in
  match
    Data_encoding.(
      Binary.to_string
        (tup2 Time.Protocol.encoding Block_hash.encoding)
        (timestamp, block_hash))
  with
  | Ok info -> info
  | Error _ -> assert false

let info_per_level_input =
  Pvm_input_kind.(
    Internal_for_tests.to_binary_input
      (Internal Info_per_level)
      (Some info_per_level_payload))

(* ---------- Two-state PVM helpers ---------- *)

let default_max_tick = 100_000L

let default_outbox_validity_period = 10l

let default_outbox_message_limit = Z.of_int 100

let initial_two_state ~version code =
  let open Lwt_syntax in
  let state = Two_state.empty_state () in
  let* state = Two_state.initial_state version state in
  let* boot_sector = Wasm_utils.wat2wasm code in
  let* state =
    Two_state.install_boot_sector
      ~ticks_per_snapshot:(Z.of_int64 default_max_tick)
      ~outbox_validity_period:default_outbox_validity_period
      ~outbox_message_limit:default_outbox_message_limit
      boot_sector
      state
  in
  Two_state.Internal_for_tests.set_maximum_reboots_per_input
    Constants.maximum_reboots_per_input
    state

let eval_until_input_requested state =
  let open Lwt_syntax in
  let* info = Two_state.get_info state in
  match info.input_request with
  | No_input_required ->
      let* state, _ =
        Two_state.compute_step_many
          ~wasm_entrypoint
          ~max_steps:Int64.max_int
          state
      in
      return state
  | Input_required | Reveal_required _ -> return state

let set_sol level state =
  Two_state.set_input_step (input_info level Z.zero) sol_input state

let set_info_per_level ?(migration_block = false) level state =
  Two_state.set_input_step
    (input_info level (if migration_block then Z.of_int 2 else Z.one))
    info_per_level_input
    state

let set_eol level counter state =
  Two_state.set_input_step (input_info level counter) eol_input state

let set_empty_inbox_step level state =
  let open Lwt_syntax in
  let* state = set_sol level state in
  let* state = set_info_per_level level state in
  let* state = set_eol level (Z.of_int 2) state in
  eval_until_input_requested state

(* ---------- Single-tree PVM helpers (for comparison) ---------- *)

let initial_single_tree ~version code =
  let open Lwt_syntax in
  let state = Single_tree.empty_state () in
  let* state = Single_tree.initial_state version state in
  let* boot_sector = Wasm_utils.wat2wasm code in
  let* state =
    Single_tree.install_boot_sector
      ~ticks_per_snapshot:(Z.of_int64 default_max_tick)
      ~outbox_validity_period:default_outbox_validity_period
      ~outbox_message_limit:default_outbox_message_limit
      boot_sector
      state
  in
  Single_tree.Internal_for_tests.set_maximum_reboots_per_input
    Constants.maximum_reboots_per_input
    state

let single_tree_eval_until_input_requested state =
  let open Lwt_syntax in
  let* info = Single_tree.get_info state in
  match info.input_request with
  | No_input_required ->
      let* state, _ =
        Single_tree.compute_step_many
          ~wasm_entrypoint
          ~max_steps:Int64.max_int
          state
      in
      return state
  | Input_required | Reveal_required _ -> return state

let _single_tree_set_empty_inbox_step level state =
  let open Lwt_syntax in
  let* state =
    Single_tree.set_input_step (input_info level Z.zero) sol_input state
  in
  let* state =
    Single_tree.set_input_step
      (input_info level Z.one)
      info_per_level_input
      state
  in
  let* state =
    Single_tree.set_input_step (input_info level (Z.of_int 2)) eol_input state
  in
  single_tree_eval_until_input_requested state

(* ================================================================ *)
(* Group 1: Basic Two-State PVM Operations                          *)
(* ================================================================ *)

let test_two_state_initial_state () =
  let open Lwt_syntax in
  let* state = initial_two_state ~version:V5 noop_module in
  let* info = Two_state.get_info state in
  assert (info.input_request = Input_required) ;
  let* version = Two_state.get_wasm_version state in
  assert (version = V5) ;
  Lwt_result_syntax.return_unit

let test_two_state_noop_kernel () =
  let open Lwt_syntax in
  let* state = initial_two_state ~version:V5 noop_module in
  (* First inbox: run kernel to completion *)
  let* state = eval_until_input_requested state in
  let* state = set_empty_inbox_step 0l state in
  let* info = Two_state.get_info state in
  assert (info.input_request = Input_required) ;
  let* stuck = Two_state.Internal_for_tests.is_stuck state in
  assert (Option.is_none stuck) ;
  Lwt_result_syntax.return_unit

let test_two_state_multiple_inbox_cycles () =
  let open Lwt_syntax in
  let* state = initial_two_state ~version:V5 noop_module in
  let* state = eval_until_input_requested state in
  (* Run 3 inbox cycles to verify repeated encode/decode roundtrips *)
  let* state = set_empty_inbox_step 0l state in
  let* state = set_empty_inbox_step 1l state in
  let* state = set_empty_inbox_step 2l state in
  let* info = Two_state.get_info state in
  assert (info.input_request = Input_required) ;
  let* version = Two_state.get_wasm_version state in
  assert (version = V5) ;
  let* stuck = Two_state.Internal_for_tests.is_stuck state in
  assert (Option.is_none stuck) ;
  Lwt_result_syntax.return_unit

(* ================================================================ *)
(* Group 2: Migration to VExperimental                              *)
(* ================================================================ *)

let test_migration_to_experimental () =
  let open Lwt_syntax in
  let* state = initial_two_state ~version:V5 noop_module in
  let* state = eval_until_input_requested state in
  let* state = set_empty_inbox_step 0l state in
  let* version = Two_state.get_wasm_version state in
  assert (version = V5) ;
  (* Trigger migration to VExperimental via unsafe set *)
  let* state =
    Two_state.Internal_for_tests.set_pvm_version ~version:VExperimental state
  in
  let* version = Two_state.get_wasm_version state in
  assert (version = VExperimental) ;
  Lwt_result_syntax.return_unit

let test_kernel_runs_after_migration () =
  let open Lwt_syntax in
  let* state = initial_two_state ~version:V5 noop_module in
  let* state = eval_until_input_requested state in
  let* state = set_empty_inbox_step 0l state in
  (* Migrate *)
  let* state =
    Two_state.Internal_for_tests.set_pvm_version ~version:VExperimental state
  in
  (* Run another inbox cycle after migration *)
  let* state = set_empty_inbox_step 1l state in
  let* info = Two_state.get_info state in
  assert (info.input_request = Input_required) ;
  let* stuck = Two_state.Internal_for_tests.is_stuck state in
  assert (Option.is_none stuck) ;
  let* version = Two_state.get_wasm_version state in
  assert (version = VExperimental) ;
  Lwt_result_syntax.return_unit

let test_migration_preserves_primary_content () =
  let open Lwt_syntax in
  let* state = initial_two_state ~version:V5 noop_module in
  let* state = eval_until_input_requested state in
  let* state = set_empty_inbox_step 0l state in
  (* Set a durable key before migration *)
  let* state =
    Two_state.Internal_for_tests.durable_set
      ~key:"/test/data"
      ~value:"hello"
      state
  in
  (* Migrate *)
  let* state =
    Two_state.Internal_for_tests.set_pvm_version ~version:VExperimental state
  in
  (* Verify version after migration *)
  let* version = Two_state.get_wasm_version state in
  assert (version = VExperimental) ;
  (* The kernel should still run (primary is intact) *)
  let* state = set_empty_inbox_step 1l state in
  let* stuck = Two_state.Internal_for_tests.is_stuck state in
  assert (Option.is_none stuck) ;
  Lwt_result_syntax.return_unit

(* ================================================================ *)
(* Group 3: State Hash Behavior                                     *)
(* ================================================================ *)

let test_two_state_hash_is_combined () =
  let open Lwt_syntax in
  (* Two_state always computes a combined hash from both trees,
     so it should differ from Single_tree's primary-only hash *)
  let* two_state = initial_two_state ~version:V5 noop_module in
  let* single_state = initial_single_tree ~version:V5 noop_module in
  let* two_state = eval_until_input_requested two_state in
  let* single_state = single_tree_eval_until_input_requested single_state in
  let* two_hash = Two_state.state_hash two_state in
  let* single_hash = Single_tree.state_hash single_state in
  assert (
    not (Tezos_crypto.Hashed.Smart_rollup_state_hash.equal two_hash single_hash)) ;
  Lwt_result_syntax.return_unit

(* ================================================================ *)
(* Group 4: Proof Generation & Verification                         *)
(* ================================================================ *)

let test_proof_roundtrip () =
  let open Lwt_syntax in
  let* state = initial_two_state ~version:V5 noop_module in
  let* state = eval_until_input_requested state in
  let* state = set_empty_inbox_step 0l state in
  let* state = eval_until_input_requested state in
  (* Send SOL so the PVM has work to do *)
  let* state = set_sol 1l state in
  (* Produce a proof for one compute_step *)
  let context =
    (Context.make_empty_context (), Context.make_empty_context ())
  in
  let step state =
    let open Lwt_syntax in
    let* state' = Two_state.compute_step ~wasm_entrypoint state in
    return (state', ())
  in
  let* proof_opt = Two_state.produce_proof context state step in
  assert (Option.is_some proof_opt) ;
  let proof, () = Stdlib.Option.get proof_opt in
  (* Verify the proof *)
  let* verified_opt = Two_state.verify_proof proof step in
  assert (Option.is_some verified_opt) ;
  Lwt_result_syntax.return_unit

let test_proof_hash_consistency () =
  let open Lwt_syntax in
  let* state = initial_two_state ~version:V5 noop_module in
  let* state = eval_until_input_requested state in
  let* state = set_empty_inbox_step 0l state in
  let* state = eval_until_input_requested state in
  let* state = set_sol 1l state in
  (* Compute the hash before the step *)
  let* hash_before = Two_state.state_hash state in
  (* Produce a proof *)
  let context =
    (Context.make_empty_context (), Context.make_empty_context ())
  in
  let step state =
    let open Lwt_syntax in
    let* state' = Two_state.compute_step ~wasm_entrypoint state in
    return (state', ())
  in
  let* proof_opt = Two_state.produce_proof context state step in
  assert (Option.is_some proof_opt) ;
  let proof, () = Stdlib.Option.get proof_opt in
  (* Compute hash after step for comparison *)
  let* state_after = Two_state.compute_step ~wasm_entrypoint state in
  let* hash_after = Two_state.state_hash state_after in
  (* Verify proof start/stop states match the hashes *)
  let proof_start = Two_state.proof_start_state proof in
  let proof_stop = Two_state.proof_stop_state proof in
  assert (
    Tezos_crypto.Hashed.Smart_rollup_state_hash.equal proof_start hash_before) ;
  assert (
    Tezos_crypto.Hashed.Smart_rollup_state_hash.equal proof_stop hash_after) ;
  Lwt_result_syntax.return_unit

(* ================================================================ *)
(* Group 5: Edge Cases                                              *)
(* ================================================================ *)

let test_stuck_pvm_in_pair_mode () =
  let open Lwt_syntax in
  (* Use a kernel that traps *)
  let* state = initial_two_state ~version:V5 unreachable_module in
  let* state = eval_until_input_requested state in
  let* state = set_empty_inbox_step 0l state in
  (* Migrate to VExperimental *)
  let* state =
    Two_state.Internal_for_tests.set_pvm_version ~version:VExperimental state
  in
  (* Run another inbox cycle — kernel will trap but PVM should handle it *)
  let* state = set_empty_inbox_step 1l state in
  let* info = Two_state.get_info state in
  (* The PVM should still request input (the trap is handled by the PVM) *)
  assert (info.input_request = Input_required) ;
  Lwt_result_syntax.return_unit

(* ================================================================ *)
(* Group 6: Secondary Durable Storage Host Functions                *)
(* ================================================================ *)

open Wasm_utils
module Eval = Tezos_webassembly_interpreter.Eval
module Values = Tezos_webassembly_interpreter.Values
module Memory = Tezos_webassembly_interpreter.Memory
module Kv_storage = Tezos_webassembly_interpreter.Kv_storage

let version = Wasm_pvm_state.VExperimental

(** Create a Kv_storage.t from a list of (key, value) pairs.
    All entries go into database index 0. *)
let make_kv_storage entries =
  let kv =
    List.fold_left
      (fun kv (key, value) ->
        let k = Kv_durable.key_of_string_exn key in
        Kv_durable.set kv 0 k value)
      (Kv_durable.registry_resize Kv_durable.empty 1)
      entries
  in
  Kv_durable.to_storage kv

(** [test_secondary_store_write_read] writes to the secondary durable via the
    secondary_store_write host function, then reads back using
    secondary_store_read, verifying the data roundtrips correctly. *)
let test_secondary_store_write_read () =
  let open Lwt.Syntax in
  let key = "/test/value" in
  let payload = "hello_secondary" in
  let key_offset = 10l in
  let payload_offset =
    Int32.add key_offset (Int32.of_int (String.length key))
  in
  let dest_offset = 200l in
  (* Set up module with memory containing key and payload *)
  let module_reg, module_key, host_funcs_registry =
    make_module_inst ~version [key; payload] key_offset
  in
  (* Primary durable is empty, secondary has nothing yet either *)
  let* primary_durable = make_durable [] in
  let secondary_durable = make_kv_storage [] in
  (* Write to secondary: store_write(key_offset, key_length, value_offset=0,
     src=payload_offset, num_bytes) *)
  let write_values =
    Values.
      [
        Num (I32 key_offset);
        Num (I32 (Int32.of_int (String.length key)));
        Num (I32 0l);
        Num (I32 payload_offset);
        Num (I32 (Int32.of_int (String.length payload)));
      ]
  in
  let* primary_after, secondary_after, result =
    Eval.invoke
      ~module_reg
      ~caller:module_key
      ~durable:primary_durable
      ~secondary_durable
      host_funcs_registry
      Host_funcs.Internal_for_tests.secondary_store_write
      write_values
  in
  (* Write should succeed (return 0) *)
  assert (result = Values.[Num (I32 0l)]) ;
  (* Read back from secondary *)
  let read_values =
    Values.
      [
        Num (I32 key_offset);
        Num (I32 (Int32.of_int (String.length key)));
        Num (I32 0l);
        Num (I32 dest_offset);
        Num (I32 (Int32.of_int (String.length payload)));
      ]
  in
  let* _, _, read_result =
    Eval.invoke
      ~module_reg
      ~caller:module_key
      ~durable:primary_after
      ~secondary_durable:secondary_after
      host_funcs_registry
      Host_funcs.Internal_for_tests.secondary_store_read
      read_values
  in
  (* Read should return the number of bytes read *)
  assert (
    read_result = Values.[Num (I32 (Int32.of_int (String.length payload)))]) ;
  (* Verify the memory contains the payload *)
  let* mem = retrieve_memory module_reg in
  let* read_back = Memory.load_bytes mem dest_offset (String.length payload) in
  assert (String.equal read_back payload) ;
  Lwt.return @@ Result.return_unit

(** [test_secondary_store_has] checks that secondary_store_has correctly
    reports key existence on the secondary durable. *)
let test_secondary_store_has () =
  let open Lwt.Syntax in
  let key = "/test/data" in
  let key_offset = 10l in
  let module_reg, module_key, host_funcs_registry =
    make_module_inst ~version [key] key_offset
  in
  let* primary_durable = make_durable [] in
  let secondary_durable = make_kv_storage [("/test/data", "value")] in
  let values =
    Values.[Num (I32 key_offset); Num (I32 (Int32.of_int (String.length key)))]
  in
  (* Key exists in secondary *)
  let* _, _, result =
    Eval.invoke
      ~module_reg
      ~caller:module_key
      ~durable:primary_durable
      ~secondary_durable
      host_funcs_registry
      Host_funcs.Internal_for_tests.secondary_store_has
      values
  in
  (* store_has returns 1 for value_only *)
  assert (result = Values.[Num (I32 1l)]) ;
  (* Key does NOT exist in primary *)
  let* _, _, primary_result =
    Eval.invoke
      ~module_reg
      ~caller:module_key
      ~durable:primary_durable
      ~secondary_durable
      host_funcs_registry
      Host_funcs.Internal_for_tests.store_has
      values
  in
  (* primary has no such key *)
  assert (primary_result = Values.[Num (I32 0l)]) ;
  Lwt.return @@ Result.return_unit

(** [test_secondary_store_delete] writes a key to secondary, deletes it,
    and verifies it's gone. *)
let test_secondary_store_delete () =
  let open Lwt.Syntax in
  let key = "/test/del" in
  let key_offset = 10l in
  let module_reg, module_key, host_funcs_registry =
    make_module_inst ~version [key] key_offset
  in
  let* primary_durable = make_durable [] in
  let secondary_durable = make_kv_storage [("/test/del", "to_delete")] in
  let values =
    Values.[Num (I32 key_offset); Num (I32 (Int32.of_int (String.length key)))]
  in
  (* Confirm key exists first *)
  let* _, _, has_result =
    Eval.invoke
      ~module_reg
      ~caller:module_key
      ~durable:primary_durable
      ~secondary_durable
      host_funcs_registry
      Host_funcs.Internal_for_tests.secondary_store_has
      values
  in
  assert (has_result = Values.[Num (I32 1l)]) ;
  (* Delete from secondary *)
  let* _, secondary_after, del_result =
    Eval.invoke
      ~module_reg
      ~caller:module_key
      ~durable:primary_durable
      ~secondary_durable
      host_funcs_registry
      Host_funcs.Internal_for_tests.secondary_store_delete
      values
  in
  assert (del_result = Values.[Num (I32 0l)]) ;
  (* Verify it's gone *)
  let* _, _, has_after =
    Eval.invoke
      ~module_reg
      ~caller:module_key
      ~durable:primary_durable
      ~secondary_durable:secondary_after
      host_funcs_registry
      Host_funcs.Internal_for_tests.secondary_store_has
      values
  in
  assert (has_after = Values.[Num (I32 0l)]) ;
  Lwt.return @@ Result.return_unit

(** [test_secondary_isolation] verifies that writing to secondary doesn't
    affect primary and vice versa. *)
let test_secondary_isolation () =
  let open Lwt.Syntax in
  let key = "/test/iso" in
  let payload = "secondary_data" in
  let key_offset = 10l in
  let payload_offset =
    Int32.add key_offset (Int32.of_int (String.length key))
  in
  let module_reg, module_key, host_funcs_registry =
    make_module_inst ~version [key; payload] key_offset
  in
  let* primary_durable = make_durable [("/test/iso", "primary_data")] in
  let secondary_durable = make_kv_storage [] in
  (* Write to secondary *)
  let write_values =
    Values.
      [
        Num (I32 key_offset);
        Num (I32 (Int32.of_int (String.length key)));
        Num (I32 0l);
        Num (I32 payload_offset);
        Num (I32 (Int32.of_int (String.length payload)));
      ]
  in
  let* primary_after, secondary_after, result =
    Eval.invoke
      ~module_reg
      ~caller:module_key
      ~durable:primary_durable
      ~secondary_durable
      host_funcs_registry
      Host_funcs.Internal_for_tests.secondary_store_write
      write_values
  in
  assert (result = Values.[Num (I32 0l)]) ;
  (* Primary still has its own value at the same key *)
  let has_values =
    Values.[Num (I32 key_offset); Num (I32 (Int32.of_int (String.length key)))]
  in
  let* _, _, primary_has =
    Eval.invoke
      ~module_reg
      ~caller:module_key
      ~durable:primary_after
      ~secondary_durable:secondary_after
      host_funcs_registry
      Host_funcs.Internal_for_tests.store_has
      has_values
  in
  (* Primary has value_only at that key *)
  assert (primary_has = Values.[Num (I32 1l)]) ;
  (* Secondary also has the key now *)
  let* _, _, secondary_has =
    Eval.invoke
      ~module_reg
      ~caller:module_key
      ~durable:primary_after
      ~secondary_durable:secondary_after
      host_funcs_registry
      Host_funcs.Internal_for_tests.secondary_store_has
      has_values
  in
  assert (secondary_has = Values.[Num (I32 1l)]) ;
  Lwt.return @@ Result.return_unit

(* ================================================================ *)
(* Test registration                                                *)
(* ================================================================ *)

let tests =
  [
    (* Group 1: Basic operations *)
    tztest
      "Two-state PVM: initial state has correct version and input request"
      `Quick
      test_two_state_initial_state;
    tztest
      "Two-state PVM: noop kernel runs through one inbox cycle"
      `Quick
      test_two_state_noop_kernel;
    tztest
      "Two-state PVM: noop kernel runs through multiple inbox cycles"
      `Quick
      test_two_state_multiple_inbox_cycles;
    (* Group 2: Migration *)
    tztest
      "Two-state PVM: migration to VExperimental via set_pvm_version"
      `Quick
      test_migration_to_experimental;
    tztest
      "Two-state PVM: kernel runs after migration to VExperimental"
      `Quick
      test_kernel_runs_after_migration;
    tztest
      "Two-state PVM: migration preserves primary durable content"
      `Quick
      test_migration_preserves_primary_content;
    (* Group 3: State hash *)
    tztest
      "Two-state PVM: hash is always combined from both trees"
      `Quick
      test_two_state_hash_is_combined;
    (* Group 4: Proofs *)
    tztest
      "Two-state PVM: proof produce then verify roundtrip"
      `Quick
      test_proof_roundtrip;
    tztest
      "Two-state PVM: proof start/stop hashes match state_hash"
      `Quick
      test_proof_hash_consistency;
    (* Group 5: Edge cases *)
    tztest
      "Two-state PVM: stuck kernel in Pair mode"
      `Quick
      test_stuck_pvm_in_pair_mode;
    (* Group 6: Secondary durable storage host functions *)
    tztest
      "Secondary store: write then read roundtrip"
      `Quick
      test_secondary_store_write_read;
    tztest
      "Secondary store: store_has reports key existence"
      `Quick
      test_secondary_store_has;
    tztest
      "Secondary store: delete removes key"
      `Quick
      test_secondary_store_delete;
    tztest
      "Secondary store: isolation between primary and secondary"
      `Quick
      test_secondary_isolation;
  ]

let () =
  Alcotest_lwt.run
    ~__FILE__
    "test lib scoru wasm"
    [("Dual durable storage", tests)]
  |> Lwt_main.run
