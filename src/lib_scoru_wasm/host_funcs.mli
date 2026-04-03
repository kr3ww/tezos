(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2022 TriliTech <contact@trili.tech>                         *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

(** [lookup ~version name] retrieves or instantiates a host function
    by the given [name].

    Used to plug host function wrappers in the WASN interpreter linker. *)
val lookup :
  version:Wasm_pvm_state.version ->
  Tezos_webassembly_interpreter.Ast.name ->
  Tezos_webassembly_interpreter.Instance.extern

(** [lookup_opt ~version name] is exactly [lookup name] but returns an option instead of
      raising `Not_found`. *)
val lookup_opt :
  version:Wasm_pvm_state.version ->
  Tezos_webassembly_interpreter.Ast.name ->
  Tezos_webassembly_interpreter.Instance.extern option

(** [registry ~version ~write_debug ?storage ()] returns the host functions
    registry for the expected PVM [version], with the expected implementation
    for [write_debug], and closing the NDS host functions over [storage].

    For versions below [VExperimental], [storage] is ignored. For
    [VExperimental], [storage] determines whether NDS host functions dispatch
    to [Nds.t] or return [Nds_unavailable]. When [storage] is [None] (the
    default), all NDS host functions return [Nds_unavailable]. *)
val registry :
  version:Wasm_pvm_state.version ->
  write_debug:Builtins.write_debug ->
  ?storage:Wasm_pvm_state.Internal_state.pvm_storage ->
  unit ->
  Tezos_webassembly_interpreter.Host_funcs.registry

(** [nds_of_pvm_storage storage] extracts the [New_durable_storage.t]
    from a [pvm_storage], suitable for the [nds] field of
    {!Host_funcs.eval_storage}.  Returns [Empty] for [Irmin_only] and
    [Nds_handle nds] for [Dual]. *)
val nds_of_pvm_storage :
  Wasm_pvm_state.Internal_state.pvm_storage ->
  Tezos_webassembly_interpreter.New_durable_storage.t

(** [update_nds_in_storage pvm_storage eval_storage] propagates any
    updated NDS handle from [eval_storage] back into [pvm_storage].
    For [Dual] storage, extracts the [Nds.t] from the [Nds_handle]
    wrapper and replaces it, preserving the current [durable] field.
    For [Irmin_only], this is a no-op. *)
val update_nds_in_storage :
  Wasm_pvm_state.Internal_state.pvm_storage ->
  Tezos_webassembly_interpreter.Host_funcs.eval_storage ->
  Wasm_pvm_state.Internal_state.pvm_storage

exception Bad_input

(** A durable key was given by the kernel with a longer-than-allowed length. *)
exception Key_too_large of int

module Error : sig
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
        (** The outbox is full an cannot accept new messages at this level. Has code `-11`. *)
    | Store_invalid_subkey_index
        (** Trying to get the nth subkey, where n is too big. Has code `-12`. *)
    | Store_value_already_exists
        (** Trying to create a value at a key that already has an associated
            value. Has code `-13`. *)
    | Nds_database_not_found
        (** The database index is out of bounds for the current registry size.
            Has code `-14`. Returned by all [nds_store_*], [nds_database_get_hash],
            and [nds_registry_clear]. *)
    | Nds_key_not_found
        (** The key does not exist in the database. Has code `-15`.
            Returned by [nds_store_read] and [nds_store_value_size]. *)
    | Nds_key_too_long
        (** The key exceeds the NDS maximum key length. Has code [-16].
            Returned by all [nds_store_*] functions that take a key parameter. *)
    | Nds_offset_too_large
        (** The offset is beyond the value length. Has code `-17`.
            Returned by [nds_store_read] and [nds_store_write]. *)
    | Nds_resize_too_large
        (** The registry resize exceeds the maximum allowed size. Has code `-18`.
            Returned by [nds_registry_resize]. *)
    | Nds_unavailable
        (** NDS host function called while in [Irmin_only] mode. Has code `-19`.
            Returned by all [nds_*] functions when
            [storage = Irmin_only _]. *)
    | Nds_output_buffer_too_small
        (** The [max_bytes] argument is too small for the fixed-size output
            (hash functions require at least 32 bytes). Has code `-20`.
            Returned by [nds_database_get_hash] and [nds_registry_get_hash]. *)

  (** [code error] returns the error code associated to the error. *)
  val code : t -> int32
end

module type Memory_access = sig
  type t

  type size := int

  type addr := int32

  val store_bytes : t -> addr -> string -> unit Lwt.t

  val load_bytes : t -> addr -> size -> string Lwt.t

  val store_num :
    t -> addr -> addr -> Tezos_webassembly_interpreter.Values.num -> unit Lwt.t

  val bound : t -> int64

  val exn_to_error : default:Error.t -> exn -> Error.t
end

module Memory_access_interpreter :
  Memory_access
    with type t := Tezos_webassembly_interpreter.Instance.memory_inst

module Aux : sig
  module type S = sig
    type memory

    (** max size of intputs and outputs. *)
    val input_output_max_size : int

    (** [load_bytes ~memory ~addr ~size] extracts the bytes from the given
        adress. *)
    val load_bytes :
      memory:memory -> addr:int32 -> size:int32 -> (string, int32) result Lwt.t

    (** [aux_write_output ~input_buffer ~output_buffer ~module_inst ~src
     ~num_bytes] reads num_bytes from the memory of module_inst starting at
     src and writes this to the output_buffer. It also checks that
     the input payload is no larger than `max_output`. It returns 0 for Ok and
    1 for `output too large`.*)
    val write_output :
      output_buffer:Tezos_webassembly_interpreter.Output_buffer.t ->
      memory:memory ->
      src:int32 ->
      num_bytes:int32 ->
      int32 Lwt.t

    (** [aux_write_memory ~input_buffer ~module_inst ~level_offset
     ~id_offset ~dst ~max_bytes] reads `input_buffer` and writes its
     components to the memory of `module_inst` based on the memory
     addreses offsets described. It also checks that the input
     payload is no larger than `max_input` and crashes with `input
     too large` otherwise. It returns the size of the payload. Note
     also that, if the level increases this function also updates
     the level of the output buffer and resets its id to zero. *)
    val read_input :
      input_buffer:Tezos_webassembly_interpreter.Input_buffer.t ->
      memory:memory ->
      info_addr:int32 ->
      dst:int32 ->
      max_bytes:int32 ->
      int32 Lwt.t

    (** @since 2.0.0~r2 *)
    val store_exists :
      durable:Durable.t ->
      memory:memory ->
      key_offset:int32 ->
      key_length:int32 ->
      int32 Lwt.t

    val store_has :
      durable:Durable.t ->
      memory:memory ->
      key_offset:int32 ->
      key_length:int32 ->
      int32 Lwt.t

    (** [generic_store_delete ~kind ~durable ~memory ~key_offset ~key_length]
        either removes the value if [kind = Value] or the complete directory if
        [kind = Directory] at the given key.

        [store_delete] from version 2.0.0 is actually [generic_store_delete
        ~kind:Durable.Directory].

        @since 2.0.0~r1
    *)
    val generic_store_delete :
      kind:Durable.kind ->
      durable:Durable.t ->
      memory:memory ->
      key_offset:int32 ->
      key_length:int32 ->
      (Durable.t * int32) Lwt.t

    val store_copy :
      durable:Durable.t ->
      memory:memory ->
      from_key_offset:int32 ->
      from_key_length:int32 ->
      to_key_offset:int32 ->
      to_key_length:int32 ->
      (Durable.t * int32) Lwt.t

    val store_move :
      durable:Durable.t ->
      memory:memory ->
      from_key_offset:int32 ->
      from_key_length:int32 ->
      to_key_offset:int32 ->
      to_key_length:int32 ->
      (Durable.t * int32) Lwt.t

    (** [store_create ~durable ~memory ~key_offset ~key_length ~size] allocates
        a new value under the given [key] if it doesn't exist. Returns [0] if
        the new value has been allocated, and [Error.code
        Store_value_already_exists] (`-13`) if there was already a value. The
        function is tick safe: allocating won't write the data itself, hence the
        [size] is not limited by the maximum size of an IO. It is limited to the
        maximum size of values, which is 2GB (`Int32.max_int`).

        @since 2.0.0~r1
    *)
    val store_create :
      durable:Durable.t ->
      memory:memory ->
      key_offset:int32 ->
      key_length:int32 ->
      size:int32 ->
      (Durable.t * int32) Lwt.t

    val store_value_size :
      durable:Durable.t ->
      memory:memory ->
      key_offset:int32 ->
      key_length:int32 ->
      int32 Lwt.t

    val store_read :
      durable:Durable.t ->
      memory:memory ->
      key_offset:int32 ->
      key_length:int32 ->
      value_offset:int32 ->
      dest:int32 ->
      max_bytes:int32 ->
      int32 Lwt.t

    val store_write :
      durable:Durable.t ->
      memory:memory ->
      key_offset:int32 ->
      key_length:int32 ->
      value_offset:int32 ->
      src:int32 ->
      num_bytes:int32 ->
      (Durable.t * int32) Lwt.t

    val store_list_size :
      durable:Durable.t ->
      memory:memory ->
      key_offset:int32 ->
      key_length:int32 ->
      (Durable.t * int64) Lwt.t

    (** The current implementation of [store_get_nth_key] is not deterministic,
        and should not be used in kernel development. It cannot be removed from
        the PVM for backward compatibility reason, but it should not be used in
        any new kernel development.

        See issue https://gitlab.com/tezos/tezos/-/issues/5301
    *)
    val store_get_nth_key :
      durable:Durable.t ->
      memory:memory ->
      key_offset:int32 ->
      key_length:int32 ->
      index:int64 ->
      dst:int32 ->
      max_size:int32 ->
      int32 Lwt.t

    val store_get_hash :
      durable:Durable.t ->
      memory:memory ->
      key_offset:int32 ->
      key_length:int32 ->
      dst:int32 ->
      max_size:int32 ->
      int32 Lwt.t

    (** [reveal mem base size payload] is intended to be the function used
        by the PVM to load at most [size] bytes of the result [payload] of
        a reveal step in [mem], at address [base] *)
    val reveal :
      memory:memory ->
      dst:int32 ->
      max_bytes:int32 ->
      payload:bytes ->
      int32 Lwt.t

    (* [read_mem_for_debug ~memory ~src ~num_bytes] is a safe version of
       `Memory.load_bytes` that never fails: if [src] and [src + num_bytes] are
       out of bounds of [memory] it prints the error code, and the value in
       memory otherwise. *)
    val read_mem_for_debug :
      memory:memory -> src:int32 -> num_bytes:int32 -> string Lwt.t

    val write_debug :
      implem:Builtins.write_debug ->
      memory:memory ->
      src:int32 ->
      num_bytes:int32 ->
      unit Lwt.t
  end

  module Make (Memory_access : Memory_access) :
    S with type memory = Memory_access.t

  include
    S with type memory = Tezos_webassembly_interpreter.Instance.memory_inst
end

(** Defines the tick consumption of memory access for the host functions. *)
module Tick_model : sig
  include module type of Tezos_webassembly_interpreter.Tick_model

  (* [read_key_in_memory length] returns the tick consumption of reading a
     key of [length] bytes from the memory. *)
  val read_key_in_memory : int32 -> tick

  (* [value_written_in_memory length] returns the tick consumption of writing a
     value of [length] bytes to the memory. *)
  val value_written_in_memory : int32 -> tick

  (* [value_copied_in_memory length] returns the tick consumption of reading a
     value of [length] bytes from the memory. *)
  val value_read_from_memory : int32 -> tick

  (* [tree_access] is tick consumption of accessing a tree in the durable
     storage. *)
  val tree_access : tick

  (* [tree_move] is tick consumption of moving a tree in the durable storage. *)
  val tree_move : tick

  (* [tree_copy] is tick consumption of copying a tree in the durable
     storage. *)
  val tree_copy : tick

  (* [tree_deletion] is tick consumption of deleting a tree in the durable
     storage. *)
  val tree_deletion : tick

  (* [tree_write] is tick consumption of writing a tree in the durable
     storage. *)
  val tree_write : tick

  (* [tree_read] is tick consumption of reading a tree in the durable
     storage. *)
  val tree_read : tick

  (** {2 NDS backend tick costs}

      Placeholder values for NDS backend access. To be replaced with
      benchmarked values before production activation.

      TODO https://gitlab.com/tezos/tezos/-/issues/TZX-114 *)

  (** [nds_access] is the tick cost of one NDS backend call through the
      Rust FFI. Placeholder: 1 tick. *)
  val nds_access : tick

  (** [nds_store_read_ticks ~key_len ~bytes_read] computes the tick cost
      for [nds_store_read]. *)
  val nds_store_read_ticks : key_len:int32 -> bytes_read:int32 -> tick

  (** [nds_store_write_ticks ~key_len ~num_bytes] computes the tick cost
      for [nds_store_write]. *)
  val nds_store_write_ticks : key_len:int32 -> num_bytes:int32 -> tick

  (** [nds_store_set_ticks ~key_len ~num_bytes] computes the tick cost
      for [nds_store_set]. *)
  val nds_store_set_ticks : key_len:int32 -> num_bytes:int32 -> tick

  (** [nds_store_exists_ticks ~key_len] computes the tick cost
      for [nds_store_exists]. *)
  val nds_store_exists_ticks : key_len:int32 -> tick

  (** [nds_store_delete_ticks ~key_len] computes the tick cost
      for [nds_store_delete]. *)
  val nds_store_delete_ticks : key_len:int32 -> tick

  (** [nds_store_value_size_ticks ~key_len] computes the tick cost
      for [nds_store_value_size]. *)
  val nds_store_value_size_ticks : key_len:int32 -> tick

  (** [nds_database_get_hash_ticks] is the tick cost for
      [nds_database_get_hash]. *)
  val nds_database_get_hash_ticks : tick

  (** [nds_registry_get_hash_ticks] is the tick cost for
      [nds_registry_get_hash]. *)
  val nds_registry_get_hash_ticks : tick

  (** [nds_registry_op_ticks] is the tick cost for registry-level operations
      ([nds_registry_resize], [nds_registry_copy], [nds_registry_move],
      [nds_registry_clear]). *)
  val nds_registry_op_ticks : tick
end

module Internal_for_tests : sig
  (** The number of bytes used to store the metadata of a rollup in memory *)
  val metadata_size : int

  val write_output : Tezos_webassembly_interpreter.Instance.func_inst

  val read_input : Tezos_webassembly_interpreter.Instance.func_inst

  val store_exists : Tezos_webassembly_interpreter.Instance.func_inst

  (** [store_has] returns whether a key corresponds to a value and/or subtrees.
        Namely, it returns the following enum:
        - [0]: There is no value at [key], nor subtrees under [key].
        - [1]: There is a value at [key], but no subtrees under [key].
        - [2]: There is no value at [key], but there are subtrees under [key].
        - [3]: There is a value at [key], and subtrees under [key].
    *)
  val store_has : Tezos_webassembly_interpreter.Instance.func_inst

  val store_delete : Tezos_webassembly_interpreter.Instance.func_inst

  val store_delete_value : Tezos_webassembly_interpreter.Instance.func_inst

  val store_copy : Tezos_webassembly_interpreter.Instance.func_inst

  val store_move : Tezos_webassembly_interpreter.Instance.func_inst

  val store_value_size : Tezos_webassembly_interpreter.Instance.func_inst

  val store_create : Tezos_webassembly_interpreter.Instance.func_inst

  val store_read : Tezos_webassembly_interpreter.Instance.func_inst

  val store_write : Tezos_webassembly_interpreter.Instance.func_inst

  val store_list_size : Tezos_webassembly_interpreter.Instance.func_inst

  val store_get_nth_key : Tezos_webassembly_interpreter.Instance.func_inst

  val store_get_hash : Tezos_webassembly_interpreter.Instance.func_inst

  val write_debug : Tezos_webassembly_interpreter.Instance.func_inst
end
