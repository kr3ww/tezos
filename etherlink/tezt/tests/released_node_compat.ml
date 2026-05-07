(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Etherlink / EVM node release compatibility
   Invocation:   dune exec etherlink/tezt/tests/main.exe -- -f
                 released_node_compat.ml
   Subject:      Smoke-test that the last released [octez-evm-node]
                 binary can boot against the latest-built kernel.

   The test builds the released binary in-tree via Tobi at the
   corresponding tag, then drives it through {!Test_helpers.init_sequencer_sandbox}
   in sandbox mode using {!Kernel.Latest}.  Tagged [Tag.slow] so it does
   not run in fast CI; intended for nightly / release-candidate jobs. *)

(** Bumped each time a new [octez-evm-node] tag is released. The CI
    job that runs this test relies on Tobi to check out and build the
    sources at this tag, so every value here must correspond to an
    existing [octez-evm-node-vX.Y] tag in the repository. *)
let last_released_version = "0.58"

(** [install_released_octez_evm_node ~version] uses Tobi to build the
    released [octez-evm-node] from sources at tag
    [octez-evm-node-v<version>] and returns the resolved path of the
    produced binary. The path is the dereferenced symlink under
    [_tobi/cache/], so it survives a subsequent
    [tobi install octez-evm-node] (which would repoint
    [_opam/bin/octez-evm-node] back to the development binary). *)
let install_released_octez_evm_node ~version =
  let component = Format.sprintf "octez-evm-node.octez-evm-node-v%s" version in
  let* () = Process.run "dune" ["exec"; "tobi"; "--"; "install"; component] in
  let* output =
    Process.run_and_read_stdout "readlink" ["-f"; "_opam/bin/octez-evm-node"]
  in
  return (String.trim output)

let test_released_node_runs_latest_kernel =
  Test.register
    ~__FILE__
    ~title:
      (Format.sprintf
         "released octez-evm-node v%s runs the latest-built kernel"
         last_released_version)
    ~tags:["evm"; "release_compat"; Tag.slow]
    ~uses:[Constant.WASM.evm_kernel; Constant.smart_rollup_installer]
    ~uses_admin_client:false
    ~uses_client:false
    ~uses_node:false
  @@ fun () ->
  let* released_node_path =
    install_released_octez_evm_node ~version:last_released_version
  in
  let* sequencer =
    Test_helpers.init_sequencer_sandbox ~path:released_node_path ()
  in
  (* Force one block production so the released node actually boots
     the kernel (decodes [storage_version], runs the first
     [kernel_run]) rather than just loading the snapshot. *)
  let open Rpc.Syntax in
  let*@ _level = Test_helpers.produce_block sequencer in
  Evm_node.terminate sequencer
