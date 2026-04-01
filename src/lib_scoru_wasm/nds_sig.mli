(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Module type for new durable storage (NDS) backends.

    Any concrete NDS implementation (in-memory, prove, verify) must satisfy
    this signature. The operations are split into registry-level operations
    that act on the collection of databases, and per-database operations
    that act on individual key-value pairs within a specific database. *)
module type S = sig
  (** Abstract handle to the storage backend. *)
  type t

  (** {2 Registry-level operations} *)

  (** [size t] returns the number of databases currently held in the
      registry. *)
  val size : t -> int64

  (** [resize t n] adjusts the registry to contain exactly [n] databases.
      Growing creates new empty databases; shrinking removes databases from
      the end.

      @return [Error] if the resize would exceed implementation limits. *)
  val resize : t -> int64 -> unit tzresult

  (** [copy_database t ~src ~dst] duplicates all contents of the database
      at index [src] to index [dst]. The source database remains intact.

      @return [Error] if [src] or [dst] is out of bounds. *)
  val copy_database : t -> src:int64 -> dst:int64 -> unit tzresult

  (** [move_database t ~src ~dst] transfers all contents of the database
      at index [src] to index [dst]. The source database is replaced with
      an empty database.

      @return [Error] if [src] or [dst] is out of bounds. *)
  val move_database : t -> src:int64 -> dst:int64 -> unit tzresult

  (** [clear_database t db] removes all key-value pairs from the database
      at index [db].

      @return [Error] if [db] is out of bounds. *)
  val clear_database : t -> int64 -> unit tzresult

  (** [registry_hash t] returns the Merkle root hash of the entire registry
      (all databases combined).

      @return The hash as raw bytes. *)
  val registry_hash : t -> bytes tzresult

  (** {2 Per-database operations} *)

  (** [exists t ~db ~key] checks whether [key] exists in the database at
      index [db].

      @return [Error] if [db] is out of bounds or [key] is invalid. *)
  val exists : t -> db:int64 -> key:bytes -> bool tzresult

  (** [read t ~db ~key ~offset ~len] reads up to [len] bytes starting at
      [offset] from the value associated with [key] in database [db].

      @return The bytes read, which may be shorter than [len] if the value
              is smaller.
      @return [Error] if the key is not found, [db] is out of bounds, or
              [offset] is beyond the value length. *)
  val read :
    t -> db:int64 -> key:bytes -> offset:int64 -> len:int64 -> bytes tzresult

  (** [write t ~db ~key ~offset ~value] writes [value] starting at [offset]
      into the value associated with [key] in database [db]. The value is
      extended with zero bytes if [offset] is beyond the current length.

      @return The new total length of the value.
      @return [Error] if [db] is out of bounds or [key] is invalid. *)
  val write :
    t -> db:int64 -> key:bytes -> offset:int64 -> value:bytes -> int64 tzresult

  (** [set t ~db ~key ~value] replaces the entire value associated with
      [key] in database [db].

      @return [Error] if [db] is out of bounds or [key] is invalid. *)
  val set : t -> db:int64 -> key:bytes -> value:bytes -> unit tzresult

  (** [delete t ~db ~key] removes [key] and its associated value from
      database [db].

      @return [Error] if [db] is out of bounds or [key] is invalid. *)
  val delete : t -> db:int64 -> key:bytes -> unit tzresult

  (** [value_length t ~db ~key] returns the length of the value associated
      with [key] in database [db].

      @return [Error] if the key is not found or [db] is out of bounds. *)
  val value_length : t -> db:int64 -> key:bytes -> int64 tzresult

  (** [hash t ~db] returns the Merkle root hash of the database at index
      [db].

      @return [Error] if [db] is out of bounds. *)
  val hash : t -> db:int64 -> bytes tzresult
end
