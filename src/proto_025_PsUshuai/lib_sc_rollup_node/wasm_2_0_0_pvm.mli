(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2022-2024 TriliTech <contact@trili.tech>          *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(* SPDX-FileCopyrightText: 2026 Functori, <contact@functori.com>             *)
(*                                                                           *)
(*****************************************************************************)

(** The WASM 2.0.0 PVM plugin. The default implementation uses Irmin alone. *)

include Pvm_sig.S

(** The dual-storage implementation: NDS registries in RocksDB next to Irmin. *)
module Make_dual_state (_ : Tezos_scoru_wasm_fast.Pvm.Params) : Pvm_sig.S
