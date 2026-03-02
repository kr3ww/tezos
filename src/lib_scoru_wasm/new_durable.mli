(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** A registry of flat key-value databases.

    Unlike {!Durable}, which stores data in an irmin tree with path-structured
    keys, [New_durable] provides a simple indexed collection of flat key-value
    stores. Each database in the registry is addressed by an integer index,
    and within a database, values are addressed by flat byte-string keys. *)

(** The type of a KV durable storage registry. *)
type t

(** A key for addressing values within a database. *)
type key

(** {2 Exceptions} *)

(** The key was empty or too long. *)
exception Invalid_key of string

(** No value exists at the given key. *)
exception Value_not_found

(** Attempted to read/write at an offset beyond value bounds. *)
exception Out_of_bounds of (int64 * int64)

(** Attempted to read/write more than {!max_store_io_size} bytes. *)
exception IO_too_large

(** The database index is out of the registry bounds. *)
exception Invalid_db_index of int

(** {2 Constants} *)

(** Maximum length of a key in bytes. *)
val max_key_length : int

(** Maximum number of bytes that can be read or written at once. *)
val max_store_io_size : int64

(** {2 Construction} *)

(** An empty registry with no databases. *)
val empty : t

(** {2 New_durable_storage bridge} *)

(** [New_durable_storage_empty] raised when the storage contains an unrecognized
    variant. *)
exception New_durable_storage_empty

(** [of_storage new_durable_storage] unwraps a [New_durable_storage.t] into a [t].
    Returns {!empty} for [New_durable_storage.Empty].
    @raise New_durable_storage_empty for unrecognized variants. *)
val of_storage : Tezos_webassembly_interpreter.New_durable_storage.t -> t

(** [to_storage t] wraps a [t] into a [New_durable_storage.t]. *)
val to_storage : t -> Tezos_webassembly_interpreter.New_durable_storage.t

(** {2 Registry operations} *)

(** [registry_len t] returns the number of database slots in [t]. *)
val registry_len : t -> int

(** [registry_resize t new_size] returns a registry with [new_size] slots.
    New slots are initialized as empty databases. Shrinking drops trailing
    databases.
    @raise Invalid_argument if [new_size] is negative. *)
val registry_resize : t -> int -> t

(** [registry_copy t src dst] copies the database at index [src] to
    index [dst], overwriting whatever was at [dst].
    @raise Invalid_db_index if [src] or [dst] is out of bounds. *)
val registry_copy : t -> int -> int -> t

(** [registry_move t src dst] moves the database at index [src] to
    index [dst], clearing [src].
    @raise Invalid_db_index if [src] or [dst] is out of bounds. *)
val registry_move : t -> int -> int -> t

(** [registry_clear t index] empties the database at [index].
    @raise Invalid_db_index if [index] is out of bounds. *)
val registry_clear : t -> int -> t

(** {2 Key operations} *)

(** [key_of_string_exn s] validates and returns a key.
    Keys must be non-empty and at most {!max_key_length} bytes.
    @raise Invalid_key if the string is empty or too long. *)
val key_of_string_exn : string -> key

(** [key_of_string_opt s] is the option variant of {!key_of_string_exn}. *)
val key_of_string_opt : string -> key option

(** {2 Per-database operations}

    All per-database operations take a [db_index] parameter identifying
    which database in the registry to operate on.
    @raise Invalid_db_index if [db_index] is out of bounds. *)

(** [exists t db_index key] returns [true] if a value exists at [key]
    in the database at [db_index]. *)
val exists : t -> int -> key -> bool

(** [value_length t db_index key] returns [Some length] if a value exists
    at [key], or [None] otherwise. *)
val value_length : t -> int -> key -> int64 option

(** [read t db_index key offset max_bytes] reads up to [max_bytes]
    bytes from the value at [key], starting at [offset].
    @raise Value_not_found if no value exists at [key].
    @raise Out_of_bounds if [offset] is beyond the value length.
    @raise IO_too_large if [max_bytes] exceeds {!max_store_io_size}. *)
val read : t -> int -> key -> int64 -> int64 -> string

(** [write t db_index key offset bytes] writes [bytes] at [offset]
    in the value at [key]. Creates or grows the value as needed.
    @raise Out_of_bounds if [offset] is beyond the current value length.
    @raise IO_too_large if the write size exceeds {!max_store_io_size}. *)
val write : t -> int -> key -> int64 -> string -> t

(** [set t db_index key bytes] replaces the entire value at [key]
    with [bytes]. *)
val set : t -> int -> key -> string -> t

(** [delete t db_index key] removes the value at [key]. *)
val delete : t -> int -> key -> t

(** [hash t db_index] returns a hash of the entire database at [db_index]. *)
val hash : t -> int -> Context_hash.t

(** {2 Encoding} *)

(** [data_encoding] is a [Data_encoding.t] for serializing/deserializing
    the full KV registry state. *)
val data_encoding : t Data_encoding.t
