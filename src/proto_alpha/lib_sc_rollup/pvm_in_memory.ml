(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2023 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

open Protocol.Alpha_context

(* [state] and [proof] are left abstract here so that the [Wasm] module
   can use {!Tezos_smart_rollup_wasm_in_memory.Dual_state_in_memory}
   (whose [state = tree * nds_state] and [proof = Irmin_only | Dual]
   diverge from the tree-based shape) alongside the tree-typed
   [Arith].  Callers that handle both go through the abstract [S]
   without naming the concrete state/proof type. *)
module type PVM =
  Sc_rollup.PVM.S with type context = Tezos_context_memory.Context_binary.t

module type S = sig
  include PVM

  val make_empty_context : unit -> context

  val make_empty_state : unit -> state
end

let make_empty_context =
  Tezos_context_memory.Context_binary.make_empty_context ~root:"dummy"

module Arith :
  S
    with type state = Tezos_context_memory.Context_binary.tree
     and type proof =
      Tezos_context_memory.Context_binary.Proof.tree
      Tezos_context_memory.Context_binary.Proof.t = struct
  include Sc_rollup.ArithPVM.Make (Context_helpers.In_memory)

  let make_empty_context = make_empty_context

  let make_empty_state = Tezos_context_memory.Context_binary.make_empty_tree
end

module Wasm :
  S
    with type state =
      Tezos_smart_rollup_wasm_in_memory.Dual_state_in_memory.state
     and type proof =
      Tezos_smart_rollup_wasm_in_memory.Dual_state_in_memory.proof = struct
  include Sc_rollup.Wasm_2_0_0PVM.Make_pvm (struct
    include
      (val Tezos_smart_rollup_wasm_in_memory.wasm_pvm_machine_dual
             ~config:Tezos_scoru_wasm.Wasm_pvm_config.empty)

    let compute_step =
      compute_step ~wasm_entrypoint:Tezos_scoru_wasm.Constants.wasm_entrypoint
  end)

  let make_empty_context = make_empty_context

  let make_empty_state =
    Tezos_smart_rollup_wasm_in_memory.Dual_state_in_memory.empty_state
end
