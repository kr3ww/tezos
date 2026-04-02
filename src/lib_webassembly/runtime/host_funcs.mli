(** Description of what memories are currently available. *)
type available_memories =
  | No_memories_during_init
  | Available_memories of Instance.memory_inst Instance.Vector.t

type reveal_destination = {base : int32; max_bytes : int32}

type reveal =
  | Reveal_raw of string
      (** The interpretation of the payload of [Reveal_raw] is delegated to
          the consumer of the interpreter. In the context of the WASM PVM,
          the contents is expected to be compatible with
          [Sc_rollup_reveal_hash.encoding]. *)

type ticks = Z.t

type reveal_func =
  available_memories ->
  Values.value list ->
  (reveal * reveal_destination, int32) result Lwt.t

(** [storage_selector] is a GADT witness that ties each host function to
    the storage type it operates on.  Pattern-matching on the constructor
    recovers the concrete type, so storage dispatch is fully type-safe. *)
type _ storage_selector =
  | Sel_durable : Durable_storage.t storage_selector
  | Sel_nds : New_durable_storage.t storage_selector

(** Unified storage threaded through the interpreter's step functions.
    Combines the Irmin-based durable storage and the new durable storage
    (NDS) handle into a single value, avoiding the bug where one branch
    silently discards the other's update. *)
type eval_storage = {durable : Durable_storage.t; nds : New_durable_storage.t}

(** [select_storage sel storage] extracts the storage component indicated
    by the GADT witness [sel].

    @param sel      A {!storage_selector} witness.
    @param storage  The unified {!eval_storage} record. *)
val select_storage : 'a storage_selector -> eval_storage -> 'a

(** [update_selected sel storage value] returns a new {!eval_storage}
    with the component indicated by [sel] replaced by [value].

    Invariant: the other component is preserved unchanged.

    @param sel      A {!storage_selector} witness.
    @param storage  The unified {!eval_storage} record.
    @param value    The updated storage value. *)
val update_selected : 'a storage_selector -> eval_storage -> 'a -> eval_storage

(** The type of a Host function implementation.  [Host_func (sel, f)]
    pairs a {!storage_selector} witness with the function body so that
    the interpreter can dispatch to the correct storage field in a
    type-safe manner. *)
type host_func =
  | Host_func :
      'a storage_selector
      * (Input_buffer.t ->
        Output_buffer.t ->
        'a ->
        available_memories ->
        Values.value list ->
        ('a * Values.value list * ticks) Lwt.t)
      -> host_func
  | Reveal_func of reveal_func

(** An (immutable) host function registry builder that can be turned
    into a registry using {!construct}. *)
type builder

(** A registry builder without any host functions. *)
val empty_builder : builder

(** [with_host_function ~global_name ~implem] adds the implementation
    of a named host function in the builder. Will erase a previous
    implementation for the given name. *)
val with_host_function :
  global_name:string -> implem:host_func -> builder -> builder

(** A (mutable) host function registry *)
type registry

(** [empty ()] creates a new empty registry *)
val empty : unit -> registry

(** [register ~func_name implem] registers the implementation of a
    named host function in the global symbol table. Will erase a
    previous implementation for the given name. *)
val register : global_name:string -> host_func -> registry -> unit

(** [lookup ~func_name] looks for the implementation of a named host
    function in the global symbol table. May raise [Not_found].*)
val lookup : global_name:string -> registry -> host_func

(** [construct builder] creates a new registry from the blueprint
    encoded in [builder]. *)
val construct : builder -> registry
