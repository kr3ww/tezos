(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Lib_smart_rollup_wasm_in_memory dual state
    Invocation:   dune exec src/lib_smart_rollup_wasm_in_memory/test/main.exe \
                    -- --file test_nds_dual_write_kernel.ml
    Subject:      Runs the [nds_dual_write] test kernel through real
                  [kernel_run] ticks on the in-memory dual machine. The
                  kernel originates the NDS, then writes, reads and deletes
                  the same keys in the Irmin durable storage and in the NDS.
                  The source of the kernel is [src/kernel_nds_dual_write]. *)

open Tezos_scoru_wasm
open Tztest
module Dual_lib = Tezos_smart_rollup_wasm_in_memory_dual
module Dual = Dual_lib.Dual_state

(* -------------------------------------------------------------------- *)
(* The kernel                                                           *)
(* -------------------------------------------------------------------- *)

let kernel_path =
  List.fold_left
    Filename.concat
    project_root
    [
      "src";
      "lib_scoru_wasm";
      "test";
      "wasm_kernels";
      "nds_dual_write_kernel.wasm";
    ]

let read_kernel () = Lwt_io.with_file ~mode:Lwt_io.Input kernel_path Lwt_io.read

(* Commands, as the kernel parses them: a word, then the key, then the
   value, separated by spaces. *)

let signal = "signal"

let activate = "activate"

let nds_hash = "nds-hash"

let write key value = sf "write %s %s" key value

let nds_write key value = sf "write-nds %s %s" key value

let irmin_write key value = sf "write-irmin %s %s" key value

let check key = "check " ^ key

let delete key = "delete " ^ key

(* [Canonical_rollup_signal "nds_host_functions"] as the protocol encodes
   outbox messages: union tag 3, then the payload with its big-endian
   32-bit length. *)
let nds_signal_outbox_message = "\003\000\000\000\018nds_host_functions"

(* -------------------------------------------------------------------- *)
(* Driving a dual machine                                               *)
(* -------------------------------------------------------------------- *)

(** NDS activated on chain at level 0. Thus the NDS host functions are
    enabled at every level that the tests feed. *)
let nds_activated_on_chain =
  Wasm_pvm_config.of_signals [(Wasm_pvm_config.nds_host_functions_signal, 0l)]

module Driver (M : Wasm_pvm_sig.S with type state = Dual.state) = struct
  let wasm_entrypoint = Constants.wasm_entrypoint

  (* The production tick budget of a [kernel_run]. The kernel is a real Rust
     binary, and a small test budget must not split its run across
     snapshots. *)
  let ticks_per_snapshot = Z.of_int64 11_000_000_000L

  let rec eval_until_input_requested state =
    let open Lwt_syntax in
    let* info = M.get_info state in
    match info.input_request with
    | Input_required -> return state
    | No_input_required ->
        let* state, _ticks =
          M.compute_step_many ~wasm_entrypoint ~max_steps:Int64.max_int state
        in
        eval_until_input_requested state
    | Reveal_required _ -> Stdlib.failwith "the kernel requested a reveal"

  (** A booted [Inactive] state that waits for its first inbox level. *)
  let boot () =
    let open Lwt_syntax in
    let* kernel = read_kernel () in
    let* state = M.initial_state Wasm_pvm_state.V6 (M.empty_state ()) in
    let* state =
      M.install_boot_sector
        ~ticks_per_snapshot
        ~outbox_validity_period:10l
        ~outbox_message_limit:(Z.of_int 100)
        kernel
        state
    in
    eval_until_input_requested state

  let input_info level message_counter =
    Wasm_pvm_state.
      {
        inbox_level =
          Option.value_f ~default:(fun () -> assert false)
          @@ Tezos_base.Bounded.Non_negative_int32.of_value level;
        message_counter = Z.of_int message_counter;
      }

  let info_per_level =
    Data_encoding.(
      Binary.to_string_exn
        (tup2 Time.Protocol.encoding Block_hash.encoding)
        (Time.Protocol.epoch, Block_hash.zero))

  (** Feed one inbox level made of [commands] as external messages, and
      evaluate until the kernel asks for the next level. *)
  let run_level ~level commands state =
    let open Lwt_syntax in
    let open Pvm_input_kind.Internal_for_tests in
    let set counter payload state =
      M.set_input_step (input_info level counter) payload state
    in
    let* state = set 0 (to_binary_input (Internal Start_of_level) None) state in
    let* state =
      set
        1
        (to_binary_input (Internal Info_per_level) (Some info_per_level))
        state
    in
    let* state, counter =
      List.fold_left_s
        (fun (state, counter) command ->
          let+ state =
            set counter (to_binary_input External (Some command)) state
          in
          (state, counter + 1))
        (state, 2)
        commands
    in
    let* state =
      set counter (to_binary_input (Internal End_of_level) None) state
    in
    eval_until_input_requested state

  let outbox_message ~level ~index state =
    let outbox_level =
      Option.value_f ~default:(fun () -> assert false)
      @@ Tezos_base.Bounded.Non_negative_int32.of_value level
    in
    M.get_output {outbox_level; message_index = Z.of_int index} state
end

(* -------------------------------------------------------------------- *)
(* Observing a dual state                                               *)
(* -------------------------------------------------------------------- *)

let durable_value (state : Dual.state) key =
  let open Lwt_syntax in
  let* storage = Dual.Encoding_runner.decode_storage state in
  let durable = Wasm_pvm_state.Internal_state.durable_of storage in
  Durable.find_value_as_bytes durable (Durable.key_of_string_exn key)

let result_path = "/dual/result"

let error_path = "/dual/error"

let nds_db_hash_path = "/dual/nds_db_hash"

let sentinel_path = "/kernel/env/activate_nds"

let is_active (state : Dual.state) =
  match state.nds with Active _ -> true | Inactive | In_step _ -> false

let nds_hash_marker (state : Dual.state) =
  Dual.Internal_for_tests.read_nds_hash state.irmin

let pp_value fmt = function
  | None -> Format.fprintf fmt "absent"
  | Some bytes -> Format.fprintf fmt "%S" (Bytes.to_string bytes)

(** Check that the kernel recorded [result] (and [error], absent by
    default) for its last command. *)
let check_outcome ~__LOC__ ?error state result =
  let open Lwt_syntax in
  let expect key expected =
    let+ value = durable_value state key in
    let expected = Option.map Bytes.of_string expected in
    if not (Option.equal Bytes.equal value expected) then
      Test.fail
        ~__LOC__
        "kernel recorded %a at %s, expected %a"
        pp_value
        value
        key
        pp_value
        expected
  in
  let* () = expect result_path (Some result) in
  expect error_path error

let check_durable ~__LOC__ state key expected =
  let open Lwt_syntax in
  let+ value = durable_value state key in
  let expected = Option.map Bytes.of_string expected in
  if not (Option.equal Bytes.equal value expected) then
    Test.fail
      ~__LOC__
      "durable value at %s is %a, expected %a"
      key
      pp_value
      value
      pp_value
      expected

let check_active ~__LOC__ state expected =
  if is_active state <> expected then
    Test.fail
      ~__LOC__
      "the NDS is %s, expected it %s"
      (if is_active state then "active" else "inactive")
      (if expected then "active" else "inactive")

let check_marker ~__LOC__ state expected =
  let open Lwt_syntax in
  let+ marker = nds_hash_marker state in
  if Option.is_some marker <> expected then
    Test.fail
      ~__LOC__
      "the /pvm/nds_hash marker is %s, expected it %s"
      (if Option.is_some marker then "present" else "absent")
      (if expected then "present" else "absent")

(* -------------------------------------------------------------------- *)
(* Tests                                                                *)
(* -------------------------------------------------------------------- *)

module Activated =
  Driver ((val Dual_lib.wasm_pvm_machine ~config:nds_activated_on_chain))

module Not_activated =
  Driver ((val Dual_lib.wasm_pvm_machine ~config:Wasm_pvm_config.empty))

(* The kernel writes the sentinel. At the end of the same [kernel_run], the
   VM creates the NDS, writes the marker and keeps the sentinel. *)
let test_kernel_activates_nds () =
  let open Lwt_result_syntax in
  let*! state = Activated.boot () in
  check_active ~__LOC__ state false ;
  let*! () = check_marker ~__LOC__ state false in
  let*! state = Activated.run_level ~level:1l [activate] state in
  let*! () = check_outcome ~__LOC__ state "ok" in
  check_active ~__LOC__ state true ;
  let*! () = check_marker ~__LOC__ state true in
  let*! () = check_durable ~__LOC__ state sentinel_path (Some "\000") in
  return_unit

(* Without the Layer 1 signal, the sentinel has no effect. The durable
   storage keeps the request of the kernel, but the VM does not create the
   NDS. *)
let test_not_activated_on_chain_ignores_sentinel () =
  let open Lwt_result_syntax in
  let*! state = Not_activated.boot () in
  let*! state = Not_activated.run_level ~level:1l [activate] state in
  let*! () = check_outcome ~__LOC__ state "ok" in
  check_active ~__LOC__ state false ;
  let*! () = check_marker ~__LOC__ state false in
  let*! () = check_durable ~__LOC__ state sentinel_path (Some "\000") in
  return_unit

(* TODO: https://linear.app/tezos/issue/TZX-198
   An NDS host call on an [Inactive] state raises an exception out of the VM,
   and so out of a rollup node. It does not return an error code. The kernel
   must write the sentinel first, and call [nds_*] only from the next
   [kernel_run]. *)
let test_nds_call_before_activation_raises () =
  let open Lwt_result_syntax in
  let*! state = Activated.boot () in
  let*! raised =
    Lwt.catch
      (fun () ->
        let open Lwt_syntax in
        let+ (_ : Dual.state) =
          Activated.run_level ~level:1l [write "/dual/k" "v"] state
        in
        None)
      (fun exn -> Lwt.return_some exn)
  in
  (match raised with
  | Some Tezos_webassembly_interpreter.Eval.Nds_host_func_without_nds_storage ->
      ()
  | Some exn ->
      Test.fail ~__LOC__ "unexpected exception %s" (Printexc.to_string exn)
  | None ->
      Test.fail ~__LOC__ "an NDS host call before activation did not raise") ;
  return_unit

(* A write to both storages reads back equal. An NDS-only write changes the
   marker but not the durable storage. A delete clears both storages. *)
let test_dual_writes_are_coherent () =
  let open Lwt_result_syntax in
  let*! state = Activated.boot () in
  let*! state = Activated.run_level ~level:1l [activate] state in
  (* The kernel records the last outcome only. Thus each check ends a level. *)
  let*! state =
    Activated.run_level
      ~level:2l
      [
        write "/dual/k1" "first value";
        write "/dual/k2" (String.make 3000 'x');
        check "/dual/k1";
      ]
      state
  in
  let*! () = check_outcome ~__LOC__ state "ok" in
  let*! state = Activated.run_level ~level:3l [check "/dual/k2"] state in
  let*! () = check_outcome ~__LOC__ state "ok" in
  let*! state = Activated.run_level ~level:4l [nds_hash] state in
  let*! () = check_outcome ~__LOC__ state "ok" in
  let*! () = check_durable ~__LOC__ state "/dual/k1" (Some "first value") in
  let*! () =
    check_durable ~__LOC__ state "/dual/k2" (Some (String.make 3000 'x'))
  in
  let*! hash_after_writes = durable_value state nds_db_hash_path in
  (match hash_after_writes with
  | Some h when Bytes.length h = 32 -> ()
  | other -> Test.fail ~__LOC__ "unexpected NDS database hash %a" pp_value other) ;
  let*! marker_after_writes = nds_hash_marker state in
  (* An NDS-only write changes the marker and the database hash. The durable
     storage does not get the key. *)
  let*! state =
    Activated.run_level
      ~level:5l
      [nds_write "/dual/k3" "nds only"; nds_hash]
      state
  in
  let*! () = check_outcome ~__LOC__ state "ok" in
  let*! () = check_durable ~__LOC__ state "/dual/k3" None in
  let*! marker_after_nds_write = nds_hash_marker state in
  if Option.equal Bytes.equal marker_after_writes marker_after_nds_write then
    Test.fail
      ~__LOC__
      "an NDS-only write left the /pvm/nds_hash marker unchanged" ;
  let*! hash_after_nds_write = durable_value state nds_db_hash_path in
  if Option.equal Bytes.equal hash_after_writes hash_after_nds_write then
    Test.fail ~__LOC__ "an NDS-only write left the NDS database hash unchanged" ;
  (* A dual delete clears both sides. *)
  let*! state = Activated.run_level ~level:6l [delete "/dual/k1"] state in
  let*! () = check_outcome ~__LOC__ state "ok" in
  let*! () = check_durable ~__LOC__ state "/dual/k1" None in
  (* A check of a deleted key gives a host error on the durable side. *)
  let*! state = Activated.run_level ~level:7l [check "/dual/k1"] state in
  let*! () = check_outcome ~__LOC__ state ~error:"PathNotFound" "error" in
  return_unit

(* The kernel reports a value that differs between the two storages. *)
let test_mismatch_is_reported () =
  let open Lwt_result_syntax in
  let*! state = Activated.boot () in
  let*! state = Activated.run_level ~level:1l [activate] state in
  let*! state =
    Activated.run_level
      ~level:2l
      [write "/dual/k" "same"; nds_write "/dual/k" "diff"; check "/dual/k"]
      state
  in
  let*! () = check_outcome ~__LOC__ state ~error:"values differ" "mismatch" in
  let*! state =
    Activated.run_level
      ~level:3l
      [nds_write "/dual/k" "longer"; check "/dual/k"]
      state
  in
  let*! () =
    check_outcome
      ~__LOC__
      state
      ~error:"value sizes differ: irmin 4, nds 6"
      "mismatch"
  in
  (* A mismatch from the Irmin side. *)
  let*! state =
    Activated.run_level
      ~level:4l
      [irmin_write "/dual/k" "LONGER"; check "/dual/k"]
      state
  in
  let*! () = check_outcome ~__LOC__ state ~error:"values differ" "mismatch" in
  return_unit

(* The signal command emits the canonical-rollup outbox message that the
   protocol decodes as [Canonical_rollup_signal "nds_host_functions"]. *)
let test_signal_is_written_to_the_outbox () =
  let open Lwt_result_syntax in
  let*! state = Activated.boot () in
  let*! state = Activated.run_level ~level:1l [signal] state in
  let*! () = check_outcome ~__LOC__ state "ok" in
  let*! message = Activated.outbox_message ~level:1l ~index:0 state in
  (match message with
  | Some message when String.equal message nds_signal_outbox_message -> ()
  | Some message -> Test.fail ~__LOC__ "unexpected outbox message %S" message
  | None -> Test.fail ~__LOC__ "no outbox message at level 1") ;
  return_unit

let test_unknown_command_is_reported () =
  let open Lwt_result_syntax in
  let*! state = Activated.boot () in
  let*! state = Activated.run_level ~level:1l ["bogus"] state in
  let*! () = check_outcome ~__LOC__ state ~error:"unknown command" "unknown" in
  return_unit

let tests =
  [
    tztest "kernel sentinel activates the NDS" `Quick test_kernel_activates_nds;
    tztest
      "NDS not activated on chain: sentinel recorded, no activation"
      `Quick
      test_not_activated_on_chain_ignores_sentinel;
    tztest
      "NDS host call before activation raises"
      `Quick
      test_nds_call_before_activation_raises;
    tztest
      "dual writes, NDS-only writes and deletes stay coherent"
      `Quick
      test_dual_writes_are_coherent;
    tztest "a storage mismatch is reported" `Quick test_mismatch_is_reported;
    tztest
      "signal command writes the canonical-rollup outbox message"
      `Quick
      test_signal_is_written_to_the_outbox;
    tztest "unknown command is reported" `Quick test_unknown_command_is_reported;
  ]

let () =
  Alcotest_lwt.run
    ~__FILE__
    "test lib smart rollup wasm in memory"
    [("nds_dual_write kernel", tests)]
  |> Lwt_main.run
