(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2022-2023 TriliTech <contact@trili.tech>                    *)
(* Copyright (c) 2022-2024 Nomadic Labs <contact@nomadic-labs.com>           *)
(*                                                                           *)
(*****************************************************************************)

module type S = Pvm_sig.S

module type STATE_ACCESS = Pvm_sig.STATE_ACCESS

let of_kind : Kind.t -> (module S) = function
  | Example_arith -> (module Arith_pvm)
  | Wasm_2_0_0 -> (module Wasm_2_0_0_pvm)
  | Riscv -> (module Riscv_pvm)

module Dual_wrapper = Wasm_2_0_0_dual_state.Wrapper

(* [of_pvmstate] gives no evaluation, so [Default_params] suffices. *)
module Dual_state_inert =
  Wasm_2_0_0_pvm.Make_dual_state (Tezos_scoru_wasm_fast.Pvm.Default_params)

(* [of_kind] cannot distinguish the WASM backends: it gives Irmin-only. *)
let of_pvmstate : Kind.t -> _ Context.pvmstate -> (module STATE_ACCESS) =
 fun kind state ->
  match kind with
  | Wasm_2_0_0 when Dual_wrapper.handles_pvmstate state ->
      (module Dual_state_inert)
  | Example_arith | Wasm_2_0_0 | Riscv ->
      (module (val of_kind kind) : STATE_ACCESS)

(* The config carries the recorded level, so every evaluator respects it. *)
let of_node_ctxt (node_ctxt : _ Node_context.t) =
  match node_ctxt.kind with
  | Wasm_2_0_0 when Dual_wrapper.handles_index node_ctxt.context ->
      let index = Dual_wrapper.of_node_context node_ctxt.context in
      let module P = struct
        let config = Nds_activation.wasm_config (Reference.get node_ctxt.nds)

        let make_empty_nds = Some (Wasm_2_0_0_dual_state.make_empty_nds index)
      end in
      let module M = Wasm_2_0_0_pvm.Make_dual_state (P) in
      (module M : S)
  | Example_arith | Wasm_2_0_0 | Riscv -> of_kind node_ctxt.kind

let context : Kind.t -> (module Context_sigs.S) =
  let module Irmin_context = struct
    include Irmin_context

    let load ~cache_size path = load ~cache_size path
  end in
  function
  | Example_arith -> (module Irmin_context)
  | Wasm_2_0_0 -> (module Irmin_context)
  | Riscv -> (module Riscv_context)

let nds_context : Kind.t -> (module Context_sigs.S) option = function
  | Wasm_2_0_0 -> Some (module Wasm_2_0_0_dual_state.Dual_context)
  | Example_arith | Riscv -> None
