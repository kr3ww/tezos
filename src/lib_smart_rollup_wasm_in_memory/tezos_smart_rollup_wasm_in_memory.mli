(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2022-2023 TriliTech <contact@trili.tech>          *)
(* SPDX-FileCopyrightText: 2022 Marigold <contact@marigold.dev>              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** In-memory state backend for the WASM PVM, backed by
    {!Tezos_context_memory.Context_binary}.

    This module provides the tree-based state representation and proof
    machinery needed to run and verify the WASM PVM without an on-disk
    Irmin context. *)

(** In-memory state implementation satisfying {!Wasm_pvm_sig.STATE_PROOF}.

    Uses {!Tezos_context_memory.Context_binary} as the underlying tree
    backend, providing proof production and verification over binary
    Merkle trees. *)
module State_in_memory :
  Tezos_scoru_wasm.Wasm_pvm_sig.STATE_PROOF
    with type context = Tezos_context_memory.Context_binary.t
     and type state = Tezos_context_memory.Context_binary.tree
     and type proof =
      Tezos_context_memory.Context_binary.Proof.tree
      Tezos_context_memory.Context_binary.Proof.t

(** Full WASM PVM machine instantiated over {!State_in_memory}. *)
module Wasm_pvm_in_memory :
  Tezos_scoru_wasm.Wasm_pvm_sig.S
    with type context = State_in_memory.context
     and type state = State_in_memory.state
     and type proof = State_in_memory.proof

(** In-memory dual-storage state. The state pairs a primary Irmin tree
    with a secondary {!Nds_in_memory_backend.t} (NDS registry). *)
module State_in_memory_dual :
  Tezos_scoru_wasm.Wasm_pvm_sig.STATE_PROOF
    with type context =
      Tezos_context_memory.Context_binary.t * Nds_in_memory_backend.context
     and type state =
      Tezos_context_memory.Context_binary.tree * Nds_in_memory_backend.t
     and type proof =
      Tezos_context_memory.Context_binary.Proof.tree
      Tezos_context_memory.Context_binary.Proof.t
      * Nds_in_memory_backend.proof

(** Full WASM PVM machine with dual durable storage (primary Irmin tree
    + secondary NDS), instantiated over {!State_in_memory_dual}. *)
module Wasm_pvm_in_memory_dual_state :
  Tezos_scoru_wasm.Wasm_pvm_sig.S
    with type context = State_in_memory_dual.context
     and type state = State_in_memory_dual.state
     and type proof = State_in_memory_dual.proof
