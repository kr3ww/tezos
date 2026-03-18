(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(** In-memory implementation of the RISC-V new durable storage. *)

type error +=
  | Invalid_argument of
      Octez_riscv_nds_memory_api.Octez_riscv_durable_storage_in_memory_api
      .invalid_argument_error

module Registry : sig
  (** Abstract type representing an in-memory durable storage registry.
      A registry manages a collection of databases. *)
  type t

  (** [create ()] allocates a new empty registry. *)
  val create : unit -> t

  (** [size registry] returns the number of databases currently held in
      [registry]. *)
  val size : t -> int64

  (** [resize registry n] adjusts [registry] to contain exactly [n]
      databases. Growing creates new empty databases; shrinking removes
      databases from the end. *)
  val resize : t -> int64 -> unit tzresult

  (** [copy_database registry ~src ~dst] duplicates all contents of the database
      at index [src] to index [dst] in [registry]. The source database remains
      intact. Copying to the same index is a no-op. *)
  val copy_database : t -> src:int64 -> dst:int64 -> unit tzresult

  (** [move_database registry ~src ~dst] transfers all contents of the database
      at index [src] to index [dst] in [registry]. The source database is
      replaced with an empty database. Moving to the same index is a no-op. *)
  val move_database : t -> src:int64 -> dst:int64 -> unit tzresult
end

(** Per-database operations within a registry. *)
module Database : sig
  (** [exists registry db_index key] returns [true] if [key] exists in the
      database at [db_index]. *)
  val exists : Registry.t -> int64 -> bytes -> bool tzresult

  (** [value_length registry db_index key] returns the byte length of the
      value stored at [key] in the database at [db_index]. *)
  val value_length : Registry.t -> int64 -> bytes -> int64 tzresult

  (** [read registry db_index key offset len] reads up to [len] bytes starting
      at [offset] from the value at [key] in the database at [db_index]. *)
  val read : Registry.t -> int64 -> bytes -> int64 -> int64 -> bytes tzresult

  (** [write registry db_index key offset value] writes [value] at [offset]
      within the entry at [key] in the database at [db_index], returning the
      number of bytes written. *)
  val write : Registry.t -> int64 -> bytes -> int64 -> bytes -> int64 tzresult

  (** [set registry db_index key value] replaces the value at [key] with
      [value] in the database at [db_index]. *)
  val set : Registry.t -> int64 -> bytes -> bytes -> unit tzresult

  (** [delete registry db_index key] removes the entry at [key] from the
      database at [db_index]. *)
  val delete : Registry.t -> int64 -> bytes -> unit tzresult

  (** [hash registry db_index] returns the hash of the database at [db_index]
      as raw bytes. *)
  val hash : Registry.t -> int64 -> bytes tzresult
end
