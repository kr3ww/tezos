(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** NDS proof types and state hash composition.

    This module defines the NDS proof record and a helper for combining
    Irmin and NDS state hashes into a single composite hash.

    The {!nds_proof} type is defined here (in [lib_scoru_wasm]) rather
    than in [lib_riscv_nds] to avoid a layering inversion.
    [lib_riscv_nds] works only with raw [bytes]; the proof record
    assembly is the caller's responsibility. *)

(** An NDS proof produced by {!Nds_memory.RegistryProve.produce_proof}
    and consumed by {!Nds_memory.RegistryVerify.start_verify}.

    Invariants:
    - [start_hash] and [stop_hash] are 32-byte Blake2b hashes of the
      NDS registry state before and after the tick step.
    - [serialised] contains the opaque proof bytes produced by the Rust
      FFI; the format is internal to [lib_riscv_nds]. *)
type nds_proof = {start_hash : bytes; stop_hash : bytes; serialised : bytes}

(** Encoding for {!nds_proof}.

    Layout: three required [bytes] fields named ["start_hash"],
    ["stop_hash"], and ["serialised"]. *)
val nds_proof_encoding : nds_proof Data_encoding.t

(** Returned by {!combine_state_hashes} when [nds_hash] does not have
    exactly 32 bytes.

    Invariant: this error is [Permanent] and indicates a bug in the Rust
    FFI layer returning a hash of unexpected length. *)
type error += Nds_hash_wrong_length of {actual : int}

(** [combine_state_hashes ~irmin_hash ~nds_hash] produces a composite
    state hash by concatenating the bytes of [irmin_hash] and
    [nds_hash], then hashing the result via {!Context_hash.hash_bytes}
    and converting to a {!Smart_rollup_state_hash.t}.

    This is used by {!proof_start_state} and {!proof_stop_state} for
    [Dual_proof] values.

    Returns [Error [Nds_hash_wrong_length {actual}]] if
    [Bytes.length nds_hash <> 32]. *)
val combine_state_hashes :
  irmin_hash:Tezos_crypto.Hashed.Smart_rollup_state_hash.t ->
  nds_hash:bytes ->
  Tezos_crypto.Hashed.Smart_rollup_state_hash.t tzresult
