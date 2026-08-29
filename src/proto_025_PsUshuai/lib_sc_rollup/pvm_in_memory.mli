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

(** [state] and [proof] are abstract. The two PVMs below have different
    state representations: the WASM state carries an NDS handle next to its
    Irmin tree. Each module sets its own types. *)
module type S = sig
  include
    Sc_rollup.PVM.S with type context = Tezos_context_memory.Context_binary.t

  (** [make_empty_context  ()] create a new in memory context for
      a PVM. *)
  val make_empty_context : unit -> context

  (** [make_empty_state ()] create a new state with an in memory
      context for a PVM. *)
  val make_empty_state : unit -> state
end

(** [Arith]: Arith PVM with an in memory context {!Tezos_context_memory}. *)
module Arith :
  S
    with type state = Tezos_context_memory.Context_binary.tree
     and type proof =
      Tezos_context_memory.Context_binary.Proof.tree
      Tezos_context_memory.Context_binary.Proof.t

(** [Wasm] Wasm PVM with an in memory context {!Tezos_context_memory}.

    Its state and proof are those of the dual-state machine. The protocol
    environment verifies proofs with the same machine, so the protocol
    accepts a proof produced here. A state built from a bare tree (for
    example by {!Tezos_scoru_wasm_fast}) is [{irmin = tree; nds = Inactive}]. *)
module Wasm :
  S
    with type state = Tezos_smart_rollup_wasm_in_memory_dual.Dual_state.state
     and type proof = Tezos_smart_rollup_wasm_in_memory_dual.Dual_state.proof
