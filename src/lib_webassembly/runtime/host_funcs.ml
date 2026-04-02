type available_memories =
  | No_memories_during_init
  | Available_memories of Instance.memory_inst Instance.Vector.t

type reveal = Reveal_raw of string

type reveal_destination = {base : int32; max_bytes : int32}

type ticks = Z.t

type reveal_func =
  available_memories ->
  Values.value list ->
  (reveal * reveal_destination, int32) result Lwt.t

type _ storage_selector =
  | Sel_durable : Durable_storage.t storage_selector
  | Sel_nds : New_durable_storage.t storage_selector

type eval_storage = {durable : Durable_storage.t; nds : New_durable_storage.t}

let select_storage : type a. a storage_selector -> eval_storage -> a =
 fun sel storage ->
  match sel with Sel_durable -> storage.durable | Sel_nds -> storage.nds

let update_selected : type a.
    a storage_selector -> eval_storage -> a -> eval_storage =
 fun sel storage value ->
  match sel with
  | Sel_durable -> {storage with durable = value}
  | Sel_nds -> {storage with nds = value}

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

module Registry = Map.Make (String)

type builder = host_func Registry.t

let empty_builder = Registry.empty

let construct = ref

let with_host_function ~global_name ~implem builder =
  Registry.add global_name implem builder

type registry = builder ref

let empty () = construct empty_builder

let register ~global_name implem registry =
  registry := with_host_function ~global_name ~implem !registry

let lookup ~global_name registry = Registry.find global_name !registry
