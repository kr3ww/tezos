(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2022 TriliTech <contact@trili.tech>              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Error codes returned by WASM PVM host functions.

    This module is factored out of {!Host_funcs} so that satellite modules
    (e.g. {!Nds_host_funcs}) can reference error codes without creating a
    dependency cycle with {!Host_funcs}. *)

type t =
  | Store_key_too_large
      (** The store key submitted as an argument of a host function exceeds
          the authorized limit. Has code `-1`. *)
  | Store_invalid_key
      (** The store key submitted as an argument of a host function cannot be
          parsed. Has code `-2`. *)
  | Store_not_a_value
      (** The contents (if any) of the store under the key submitted as an
          argument of a host function is not a value. Has code `-3`. *)
  | Store_invalid_access
      (** An access in a value of the durable storage has failed, supposedly
          out of bounds of a value. Has code `-4`. *)
  | Store_value_size_exceeded
      (** Writing a value has exceeded 2^31 bytes. Has code `-5`. *)
  | Memory_invalid_access
      (** An address is out of bound of the memory. Has code `-6`. *)
  | Input_output_too_large
      (** The input or output submitted as an argument of a host function
          exceeds the authorized limit. Has code `-7`. *)
  | Generic_invalid_access
      (** Generic error code for unexpected errors. Has code `-8`. *)
  | Store_readonly_value
      (** A value cannot be modified if it is readonly. Has code `-9`. *)
  | Store_not_a_node
      (** There is no tree at key. It has no value, nor any subtrees.
          Has code `-10`. *)
  | Full_outbox
      (** The outbox is full and cannot accept new messages at this level.
          Has code `-11`. *)
  | Store_invalid_subkey_index
      (** Trying to get the nth subkey, where n is too big.
          Has code `-12`. *)
  | Store_value_already_exists
      (** Trying to create a value at a key that already has an associated
          value. Has code `-13`. *)
  | Nds_database_not_found
      (** The database index is out of bounds for the current registry size.
          Has code `-14`. Returned by all [nds_store_*],
          [nds_database_get_hash], and [nds_registry_clear]. *)
  | Nds_key_not_found
      (** The key does not exist in the database. Has code `-15`.
          Returned by [nds_store_read] and [nds_store_value_size]. *)
  | Nds_key_too_long
      (** The key exceeds the NDS maximum key length. Has code `-16`.
          Returned by all [nds_store_*] functions that take a key
          parameter. *)
  | Nds_offset_too_large
      (** The offset is beyond the value length. Has code `-17`.
          Returned by [nds_store_read] and [nds_store_write]. *)
  | Nds_resize_too_large
      (** The registry resize exceeds the maximum allowed size. Has code
          `-18`. Returned by [nds_registry_resize]. *)
  | Nds_unavailable
      (** NDS host function called while in [Irmin_only] mode. Has code
          `-19`. Returned by all [nds_*] functions when
          [storage = Irmin_only _]. *)
  | Nds_output_buffer_too_small
      (** The [max_bytes] argument is too small for the fixed-size output
          (hash functions require at least 32 bytes). Has code `-20`.
          Returned by [nds_database_get_hash] and
          [nds_registry_get_hash]. *)

(** [code error] returns the error code associated to the error. *)
val code : t -> int32

(** Raised when a host function receives arguments of an unexpected shape.
    Factored here so that {!Nds_host_funcs} can raise it without depending on
    {!Host_funcs}. *)
exception Bad_input
