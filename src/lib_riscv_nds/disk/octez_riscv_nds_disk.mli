(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** On-disk implementation of the RISC-V new durable storage.

    Data is persisted to disk using RocksDB. The state can be committed to
    produce an immutable snapshot identified by a content-addressed hash,
    and later restored via checkout. *)

open Intf

(** On-disk repository (directory manager).

    A repository manages the directory structure used for temporary
    databases and persistent commits. If the given path does not exist it
    is created; if it already exists it is assumed to be a valid
    repository. *)
module Repo : sig
  (** Abstract type representing an on-disk repository. *)
  type t

  (** [create path] opens or creates an on-disk repository rooted at
      [path]. The directory structure for temporary databases, database
      commits, and registry commits is initialised if absent. *)
  val create : string -> t
end

(** Proof objects for the on-disk durable storage.

    {b Note}: Currently a stub (TZX-113). *)
module Proof : PROOF

(** Normal mode: registry and database operations. *)
module Normal : sig
  module Registry : sig
    include REGISTRY

    (** [create repo] allocates a new, empty on-disk registry backed by
        [repo], with no databases. Use {!resize} to add databases. *)
    val create : Repo.t -> t

    (** [commit registry] persists the current state of all databases in
        [registry] to disk and returns the commit identifier (the Merkle
        root hash of the individual database commit hashes). The commit
        is immutable and can later be restored with {!checkout}. *)
    val commit : t -> bytes

    (** [checkout repo commit_id] restores a registry from a previously
        committed state identified by [commit_id] in [repo]. *)
    val checkout : Repo.t -> bytes -> t
  end

  (** Database key-value operations on a {!Registry.t}. See
      {!Octez_riscv_nds_common.DATABASE} for the full specification. *)
  module Database : DATABASE with type registry := Registry.t
end

(** Prove mode: registry, database, and proof lifecycle.

    In prove mode, operations are recorded to produce a proof attesting to
    the correctness of the computation.

    {b Note}: Currently a stub (TZX-113). All operations will raise a
    runtime error if called. *)
module Prove :
  PROVE
    with type normal_registry := Normal.Registry.t
     and type Proof.t = Proof.t

(** Verify mode: registry, database, and verify entry point.

    In verify mode, operations are replayed against a proof to confirm
    they produce the expected state transition.

    {b Note}: Currently a stub (TZX-114). All operations will raise a
    runtime error if called. *)
module Verify : VERIFY with type proof := Proof.t
