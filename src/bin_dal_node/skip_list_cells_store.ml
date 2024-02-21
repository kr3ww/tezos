(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2024 Functori,     <contact@functori.com>                   *)
(* Copyright (c) 2024 Nomadic Labs, <contact@nomadic-labs.com>               *)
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

module KVS = Key_value_store

let ( // ) = Filename.concat

(* Define a local unified abstraction for cells that doesn't depend on plugins'
   data representation. *)
module Cell_bytes_abstraction : sig
  type t

  val of_cell :
    (module Dal_plugin.T
       with type Skip_list.hash = 'hash
        and type Skip_list.cell = 'cell) ->
    max_encoded_cell_size:int ->
    'cell ->
    t

  val to_cell :
    (module Dal_plugin.T
       with type Skip_list.hash = 'hash
        and type Skip_list.cell = 'cell) ->
    max_encoded_cell_size:int ->
    t ->
    'cell

  val encoding : t Data_encoding.t

  val equal : t -> t -> bool
end = struct
  type t = bytes

  (* This is the encoding we use to have a fixed-size encoding for the cells of
     skip list. *)
  let cell_encoding_with_padding ~max_encoded_cell_size cell_encoding =
    let open Data_encoding in
    let data_length_encoding = uint16 in
    (* We encode the size on two bytes *)
    let full_size = max_encoded_cell_size + 2 (* 2 bytes for uint16 above. *) in
    check_size full_size
    @@ conv
         (fun v ->
           let bytes = Data_encoding.Binary.to_bytes_exn cell_encoding v in
           let len = Bytes.length bytes in
           if len > max_encoded_cell_size then
             Stdlib.failwith "Max encoded value size exceeded" ;
           if len = max_encoded_cell_size then (
             Format.eprintf "Warning: Max encoded value size reached!" ;
             (len, bytes))
           else (len, Bytes.extend bytes 0 @@ (max_encoded_cell_size - len)))
         (fun (len, bytes_with_padding) ->
           let bytes = Bytes.sub bytes_with_padding 0 len in
           Data_encoding.Binary.of_bytes_exn cell_encoding bytes)
         (obj2
            (req "size" data_length_encoding)
            (req "value_with_padding" Data_encoding.bytes))

  let of_cell (type hash cell)
      (module Plugin : Dal_plugin.T
        with type Skip_list.hash = hash
         and type Skip_list.cell = cell) ~max_encoded_cell_size (c : cell) =
    Data_encoding.Binary.to_bytes_exn
      (cell_encoding_with_padding
         ~max_encoded_cell_size
         Plugin.Skip_list.cell_encoding)
      c

  let to_cell (type hash cell)
      (module Plugin : Dal_plugin.T
        with type Skip_list.hash = hash
         and type Skip_list.cell = cell) ~max_encoded_cell_size bytes : cell =
    Data_encoding.Binary.of_bytes_exn
      (cell_encoding_with_padding
         ~max_encoded_cell_size
         Plugin.Skip_list.cell_encoding)
      bytes

  (* Once the cell is encoded with padding, we use this identity encoding for
     the KVS. The size [max_encoded_cell_size] is specified in the layout
     defined in the {!Cells} module. *)
  let encoding = Data_encoding.bytes

  let equal = Bytes.equal
end

(* Define a local unified abstraction for cells' hashes that doesn't depend on
   plugins' data representation. *)
module Hash_bytes_abstraction : sig
  type t

  val of_hash :
    (module Dal_plugin.T
       with type Skip_list.hash = 'hash
        and type Skip_list.cell = 'cell) ->
    'hash ->
    t

  val encoding : t Data_encoding.t

  val equal : t -> t -> bool
end = struct
  type t = bytes

  let of_hash (type hash cell)
      (module Plugin : Dal_plugin.T
        with type Skip_list.hash = hash
         and type Skip_list.cell = cell) (h : hash) =
    Data_encoding.Binary.to_bytes_exn Plugin.Skip_list.hash_encoding h

  let encoding = Data_encoding.bytes

  let equal = Bytes.equal
end

module Cells = struct
  type t = (Hash_bytes_abstraction.t, unit, Cell_bytes_abstraction.t) KVS.t

  let init ~node_store_dir ~skip_list_store_dir : t Lwt.t =
    let root_dir = node_store_dir // skip_list_store_dir // "cells" in
    KVS.init ~lru_size:2 ~root_dir

  let file_layout encoded_value_size ~root_dir hash =
    let hash_string =
      let bytes =
        Data_encoding.Binary.to_bytes_exn Hash_bytes_abstraction.encoding hash
      in
      Bytes.to_string bytes
    in
    let filepath = root_dir // hash_string in
    Key_value_store.layout
      ~encoded_value_size
      ~encoding:Cell_bytes_abstraction.encoding
      ~filepath
      ~eq:Cell_bytes_abstraction.equal
      ~index_of:(fun () -> 0)
      ()

  let write_values t encoded_value_size values =
    KVS.write_values ~override:true t (file_layout encoded_value_size) values

  let read_value t encoded_value_size hash =
    KVS.read_value t (file_layout encoded_value_size) hash ()

  let remove_file t encoded_value_size hash =
    KVS.remove_file t (file_layout encoded_value_size) hash
end

module Hashes = struct
  (* TODO: cannot store a list of hashes here, using the key part instead of
     unit to iterate on the number of slots. *)
  type t = (int32, unit, Hash_bytes_abstraction.t list) KVS.t

  let init ~node_store_dir ~skip_list_store_dir : t Lwt.t =
    let ( // ) = Filename.concat in
    let root_dir = node_store_dir // skip_list_store_dir // "hashes" in
    KVS.init ~lru_size:2 ~root_dir

  let file_layout encoded_value_size ~root_dir level =
    let level_string = Int32.to_string level in
    let filepath = root_dir // level_string in
    Key_value_store.layout
      ~encoded_value_size
      ~encoding:(Data_encoding.list Hash_bytes_abstraction.encoding)
      ~filepath
      ~eq:(List.equal Hash_bytes_abstraction.equal)
      ~index_of:(fun () -> 0)
      ()

  let write_values t encoded_value_size values =
    KVS.write_values ~override:true t (file_layout encoded_value_size) values

  let read_value t encoded_value_size level =
    KVS.read_value t (file_layout encoded_value_size) level ()

  let remove_file t encoded_value_size level =
    KVS.remove_file t (file_layout encoded_value_size) level
end

(* The main (exposed) content of the module. *)

type t = {
  values_store : Cells.t;
  hashes_store : Hashes.t;
  max_encoded_cell_size : int;
  encoded_hash_size : int;
}

let init ~node_store_dir ~skip_list_store_dir ~max_encoded_cell_size =
  let open Lwt_syntax in
  let* values_store = Cells.init ~node_store_dir ~skip_list_store_dir in
  let* hashes_store = Hashes.init ~node_store_dir ~skip_list_store_dir in
  (* The hashs of the skip list cells fits in 32 bytes. *)
  let encoded_hash_size = 32 in
  return {values_store; hashes_store; max_encoded_cell_size; encoded_hash_size}

let insert (type hash cell)
    {values_store; hashes_store; max_encoded_cell_size; encoded_hash_size}
    ((module Plugin : Dal_plugin.T
       with type Skip_list.hash = hash
        and type Skip_list.cell = cell) as plugin) ~level items =
  let open Lwt_result_syntax in
  let values, hashes =
    List.fold_left
      (fun (values, hashes) (hash, value) ->
        let hash = Hash_bytes_abstraction.of_hash plugin hash in
        let value =
          Cell_bytes_abstraction.of_cell plugin ~max_encoded_cell_size value
        in
        (Seq.cons (hash, (), value) values, hash :: hashes))
      (Seq.empty, [])
      items
  in
  let* () = Cells.(write_values values_store max_encoded_cell_size values) in
  Seq.cons (level, (), hashes) Seq.empty
  |> Hashes.write_values hashes_store encoded_hash_size

let find
    {
      values_store;
      hashes_store = _;
      max_encoded_cell_size;
      encoded_hash_size = _;
    } (type hash cell)
    ((module Plugin : Dal_plugin.T
       with type Skip_list.hash = hash
        and type Skip_list.cell = cell) as plugin) (hash : hash) :
    cell Error_monad.tzresult Lwt.t =
  let open Lwt_result_syntax in
  let+ cell =
    let hash = Hash_bytes_abstraction.of_hash plugin hash in
    Cells.read_value values_store max_encoded_cell_size hash
  in
  Cell_bytes_abstraction.to_cell plugin ~max_encoded_cell_size cell

let remove
    {values_store; hashes_store; max_encoded_cell_size; encoded_hash_size}
    ~level =
  let open Lwt_result_syntax in
  let* hashes = Hashes.read_value hashes_store encoded_hash_size level in
  let* () =
    List.iter_es (Cells.remove_file values_store max_encoded_cell_size) hashes
  in
  Hashes.remove_file hashes_store encoded_hash_size level
