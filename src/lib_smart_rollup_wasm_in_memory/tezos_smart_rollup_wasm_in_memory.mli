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
    Merkle trees.

    The proof type is a composite: [Irmin_proof] for ticks at protocol
    versions below [VExperimental], and [Dual_proof] when an NDS
    backend is active. Both variants carry an Irmin Merkle tree proof;
    [Dual_proof] additionally carries an {!Tezos_scoru_wasm.Nds_proof.nds_proof}. *)
module State_in_memory : sig
  include
    Tezos_scoru_wasm.Wasm_pvm_sig.STATE_PROOF
      with type context = Tezos_context_memory.Context_binary.t
       and type state = Tezos_context_memory.Context_binary.tree

  (** The Irmin Merkle tree proof type used as a component of {!proof}. *)
  type irmin_proof =
    Tezos_context_memory.Context_binary.Proof.tree
    Tezos_context_memory.Context_binary.Proof.t
end

(** Full WASM PVM machine instantiated over {!State_in_memory}. *)
module Wasm_pvm_in_memory :
  Tezos_scoru_wasm.Wasm_pvm_sig.S
    with type context = State_in_memory.context
     and type state = State_in_memory.state
     and type proof = State_in_memory.proof
