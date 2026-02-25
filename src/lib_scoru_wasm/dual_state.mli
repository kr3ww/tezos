(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Two_state :
  Wasm_pvm_sig.S
    with type context =
      Tezos_context_memory.Context_binary.context
      * Tezos_context_memory.Context_binary.context
     and type state =
      Tezos_context_memory.Context_binary.tree
      * Tezos_context_memory.Context_binary.tree
     and type proof =
      Tezos_context_memory.Context.Proof.tree
      Tezos_context_memory.Context.Proof.t
      * Tezos_context_memory.Context.Proof.tree
        Tezos_context_memory.Context.Proof.t
        option
