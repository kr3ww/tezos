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

(** NDS registry mode. The variant encodes which backend mode is
    active — [Normal] for regular execution, [Prove] during proof
    production, [Verify] during proof verification. *)
type registry =
  | Normal of Octez_riscv_nds_memory.Normal.Registry.t
  | Prove of Octez_riscv_nds_memory.Prove.Registry.t
  | Verify of Octez_riscv_nds_memory.Verify.Registry.t

(** Dual-storage state backend for the WASM PVM.

    The [state] type pairs an Irmin tree with a {!registry} variant,
    making the NDS backend and its mode explicit.
    [Encoding_runner.decode] produces
    {!Tezos_scoru_wasm.Wasm_pvm_state.Internal_state.Dual} storage by
    dispatching on the registry variant. [state_hash] combines the
    Irmin tree hash with the NDS registry hash.

    The [proof] type is a composite that pairs an Irmin tree proof with
    an NDS proof, so that both backends are covered during proof
    production and verification. *)
module Dual_state_in_memory :
  Tezos_scoru_wasm.Wasm_pvm_sig.STATE_PROOF
    with type context = State_in_memory.context
     and type state = State_in_memory.state * registry

(** Full WASM PVM machine instantiated over {!Dual_state_in_memory}.

    Uses dual storage (Irmin + NDS) for all PVM operations, enabling
    the VExperimental migration path that requires an NDS backend. *)
module Dual_wasm_pvm_in_memory :
  Tezos_scoru_wasm.Wasm_pvm_sig.S
    with type context = Dual_state_in_memory.context
     and type state = Dual_state_in_memory.state
