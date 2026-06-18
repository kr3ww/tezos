(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** On-disk NDS backend for the dual-state WASM PVM.

    Adapts the rocksdb-backed RISC-V new durable storage
    ({!Octez_riscv_nds_disk}) to the
    {!Tezos_smart_rollup_wasm_dual_state.NDS_BACKEND} interface the
    generic dual-state functor consumes. *)

type repo = Octez_riscv_nds_disk.Repo.t

val create_repo : string -> repo

(** On-disk NDS backend for
    {!Tezos_smart_rollup_wasm_dual_state.Make}. *)
module Backend :
  Tezos_smart_rollup_wasm_dual_state.NDS_BACKEND
    with module Proof = Octez_riscv_nds_disk.Proof

(** [make_empty_nds repo ()] mints a fresh [Normal]-mode registry
    against [repo].  Curried so [make_empty_nds repo] is directly the
    [~make_empty_nds] activation-boundary factory
    {!Tezos_smart_rollup_wasm_dual_state.Make.wasm_pvm_machine_dual}
    expects. *)
val make_empty_nds : repo -> unit -> Octez_riscv_nds_common.Nds.t

(** [checkout_nds repo commit_id] recovers the [Normal]-mode handle
    persisted under [commit_id] — the bytes [Backend.persist_registry]
    returned when the encoder stamped the [/pvm/nds_hash] marker.  Used
    on a daemon restart to rebuild the NDS half of a dual state from
    the marker found in the Irmin tree. *)
val checkout_nds : repo -> bytes -> Octez_riscv_nds_common.Nds.t
