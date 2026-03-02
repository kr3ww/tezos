(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

module StringMap = Map.Make (String)

(** A single flat key-value database. *)
type db = string StringMap.t

(** The registry: an array of databases indexed by position. *)
type t = {databases : db array}

type key = string

exception Invalid_key of string

exception Value_not_found

exception Out_of_bounds of (int64 * int64)

exception IO_too_large

exception Invalid_db_index of int

let max_key_length = 250

let max_store_io_size = 2048L

let empty = {databases = [||]}

(* --- New_durable_storage bridge --- *)

type Tezos_webassembly_interpreter.New_durable_storage.t += Kv of t

exception New_durable_storage_empty

let of_storage = function
  | Kv kv -> kv
  | Tezos_webassembly_interpreter.New_durable_storage.Empty -> empty
  | _ -> raise New_durable_storage_empty

let to_storage kv = Kv kv

(* --- Key validation --- *)

let key_of_string_exn s =
  if String.length s = 0 || String.length s > max_key_length then
    raise (Invalid_key s) ;
  s

let key_of_string_opt s =
  try Some (key_of_string_exn s) with Invalid_key _ -> None

(* --- Internal helpers --- *)

let check_db_index t index =
  if index < 0 || index >= Array.length t.databases then
    raise (Invalid_db_index index)

let get_db t db_index =
  check_db_index t db_index ;
  t.databases.(db_index)

let update_db t db_index db =
  let new_dbs = Array.copy t.databases in
  new_dbs.(db_index) <- db ;
  {databases = new_dbs}

(* --- Registry operations --- *)

let registry_len t = Array.length t.databases

let registry_resize t new_size =
  if new_size < 0 then invalid_arg "New_durable.registry_resize: negative size" ;
  let old_size = Array.length t.databases in
  if new_size = old_size then t
  else
    let new_dbs =
      Array.init new_size (fun i ->
          if i < old_size then t.databases.(i) else StringMap.empty)
    in
    {databases = new_dbs}

let registry_copy t src_index dst_index =
  check_db_index t src_index ;
  check_db_index t dst_index ;
  let new_dbs = Array.copy t.databases in
  new_dbs.(dst_index) <- t.databases.(src_index) ;
  {databases = new_dbs}

let registry_move t src_index dst_index =
  check_db_index t src_index ;
  check_db_index t dst_index ;
  let new_dbs = Array.copy t.databases in
  new_dbs.(dst_index) <- t.databases.(src_index) ;
  new_dbs.(src_index) <- StringMap.empty ;
  {databases = new_dbs}

let registry_clear t index =
  check_db_index t index ;
  let new_dbs = Array.copy t.databases in
  new_dbs.(index) <- StringMap.empty ;
  {databases = new_dbs}

(* --- Per-database operations --- *)

let exists t db_index key =
  let db = get_db t db_index in
  StringMap.mem key db

let value_length t db_index key =
  let db = get_db t db_index in
  match StringMap.find_opt key db with
  | None -> None
  | Some v -> Some (Int64.of_int (String.length v))

let read t db_index key offset max_bytes =
  if max_bytes > max_store_io_size then raise IO_too_large ;
  let db = get_db t db_index in
  match StringMap.find_opt key db with
  | None -> raise Value_not_found
  | Some v ->
      let len = Int64.of_int (String.length v) in
      if offset < 0L || offset >= len then raise (Out_of_bounds (offset, len)) ;
      let available = Int64.sub len offset in
      let num_bytes = Int64.to_int (min max_bytes available) in
      String.sub v (Int64.to_int offset) num_bytes

let write t db_index key offset bytes =
  let num_bytes = String.length bytes in
  if Int64.of_int num_bytes > max_store_io_size then raise IO_too_large ;
  let db = get_db t db_index in
  let current_value =
    match StringMap.find_opt key db with None -> "" | Some v -> v
  in
  let current_len = Int64.of_int (String.length current_value) in
  if offset > current_len then raise (Out_of_bounds (offset, current_len)) ;
  let end_pos = Int64.add offset (Int64.of_int num_bytes) in
  let new_len = Int64.to_int (max current_len end_pos) in
  let buf = Bytes.make new_len '\x00' in
  Bytes.blit_string current_value 0 buf 0 (String.length current_value) ;
  Bytes.blit_string bytes 0 buf (Int64.to_int offset) num_bytes ;
  let new_db = StringMap.add key (Bytes.to_string buf) db in
  update_db t db_index new_db

let set t db_index key bytes =
  let db = get_db t db_index in
  let new_db = StringMap.add key bytes db in
  update_db t db_index new_db

let delete t db_index key =
  let db = get_db t db_index in
  let new_db = StringMap.remove key db in
  update_db t db_index new_db

let hash t db_index =
  let db = get_db t db_index in
  (* Hash all key-value pairs in deterministic (sorted) order.
     Each entry is encoded as: key_len (4 bytes BE) | key | val_len (4 bytes BE) | val *)
  let buf = Buffer.create 256 in
  StringMap.iter
    (fun k v ->
      let klen = String.length k in
      let vlen = String.length v in
      Buffer.add_int32_be buf (Int32.of_int klen) ;
      Buffer.add_string buf k ;
      Buffer.add_int32_be buf (Int32.of_int vlen) ;
      Buffer.add_string buf v)
    db ;
  Context_hash.hash_string [Buffer.contents buf]

(* --- Data encoding --- *)

let db_encoding =
  let open Data_encoding in
  conv
    (fun m -> StringMap.bindings m)
    (fun l ->
      List.fold_left (fun m (k, v) -> StringMap.add k v m) StringMap.empty l)
    (list (tup2 string string))

let data_encoding =
  let open Data_encoding in
  conv
    (fun t -> Array.to_list t.databases)
    (fun l -> {databases = Array.of_list l})
    (list db_encoding)
