(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 TriliTech <contact@trili.tech>               *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Kernel SDK
   Invocation:   dune exec -- tezt/tests/main.exe -f kernel_sdk_regressions.ml
   Subject:      Regression tests that hold the public kernel-SDK API to the
                 same observable behaviour against:
                   - the in-process MockHost (via the goldenfile-based Rust
                     test in src/kernel_sdk/test_kernels/<kernel>/);
                   - the WASM PVM, originated on a real Sc_rollup_node here.

                 Both sides emit identical kernel debug streams, so the
                 expected file (tezt/tests/expected/kernel_sdk_regressions.ml/
                 <title>.out) is the single source of truth, shared with the
                 Rust goldenfile test.

                 The first test, "storage_v1", drives every reachable error
                 path of the [StorageV1] trait. Future tests in this file
                 will exercise [KeySpace] over [StorageV1] and (eventually)
                 [StorageV2] (NDS-backed). *)

let team = Tag.layer1

(** [run_kernel_regression ~kernel ()] originates a smart rollup whose
    boot kernel is [kernel] and captures every kernel debug line into
    the surrounding [Regression.register] test. The kernel is expected
    to emit one canonical line per [SmartRollupCore::write_debug] call,
    and to exit (or short-circuit) after the first invocation so we can
    diff a single advance of the L1 chain. *)
let run_kernel_regression ~kernel () =
  let protocol = Protocol.Alpha in
  let* tezos_node, client = Sc_rollup_helpers.setup_l1 protocol in
  let sc_rollup_node =
    Sc_rollup_node.create
      Operator
      tezos_node
      ~base_dir:(Client.base_dir client)
      ~kind:"wasm_2_0_0"
      ~default_operator:Constant.bootstrap1.alias
  in
  (* The kernel is too large to fit in an L1 boot_sector, so route it
     through the standard installer-kernel flow that DAL-uploads it. *)
  let* {boot_sector; _} =
    Sc_rollup_helpers.prepare_installer_kernel
      ~preimages_dir:
        (Filename.concat (Sc_rollup_node.data_dir sc_rollup_node) "wasm_2_0_0")
      kernel
  in
  let* sc_rollup_address =
    Sc_rollup_helpers.originate_sc_rollup
      ~kind:"wasm_2_0_0"
      ~boot_sector
      ~parameters_ty:"unit"
      client
  in
  let () =
    Sc_rollup_node.on_event
      sc_rollup_node
      (fun Sc_rollup_node.{name; value; _} ->
        if name = "kernel_debug.v0" then
          Regression.capture ~eol:false (JSON.as_string value))
  in
  let* () =
    Sc_rollup_node.run sc_rollup_node sc_rollup_address [Log_kernel_debug]
  in
  (* The kernel emits its full scenario set on its first invocation and
     short-circuits subsequent invocations via the [/internal/done]
     marker, so it is enough to advance a single level past origination. *)
  let* level = Node.get_level tezos_node in
  let* () = Client.bake_for_and_wait client in
  let* (_ : int) =
    Sc_rollup_node.wait_for_level ~timeout:30. sc_rollup_node (level + 1)
  in
  unit

let common_tags = [team; "kernel_sdk"; "scoru"; "regression"]

(** Drives the kernel built from
    [src/kernel_sdk/test_kernels/storage_v1_regression] through the WASM
    PVM and diffs the captured kernel debug stream against
    [tezt/tests/expected/kernel_sdk_regressions.ml/storage_v1.out].

    That same expected file is also the goldenfile asserted on by the
    native Rust test in
    [src/kernel_sdk/test_kernels/storage_v1_regression/tests/mock_host_regression.rs],
    so any divergence between MockHost and the WASM PVM fails the
    pipeline. *)
let register_storage_v1 () =
  Regression.register
    ~__FILE__
    ~title:"storage_v1"
    ~tags:(common_tags @ ["storage_v1"])
    ~uses:[Constant.WASM.storage_v1_regression; Constant.smart_rollup_installer]
    (fun () ->
      run_kernel_regression ~kernel:Constant.WASM.storage_v1_regression ())

let register () = register_storage_v1 ()
