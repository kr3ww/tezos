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

module type ARG = sig
  type hash

  type value

  type level

  val value_encoding : value Data_encoding.t

  val hash_encoding : hash Data_encoding.t

  val level_encoding : level Data_encoding.t
end

module type S = sig
  type t

  type level

  type hash

  type value

  val init : string -> string -> max_encoded_value_size:int -> t Lwt.t

  val insert : t -> level -> (hash * value) list -> unit tzresult Lwt.t

  val find : t -> hash -> value tzresult Lwt.t

  val remove : t -> level -> unit tzresult Lwt.t
end

module KVS = Key_value_store

module Make (X : ARG) :
  S with type value = X.value and type hash = X.hash and type level = X.level =
struct
  type level = X.level

  type hash = X.hash

  type value = X.value

  module Values = struct
    type nonrec t = (hash, unit, value) KVS.t

    let value_encoding_with_padding ~max_encoded_value_size =
      let open Data_encoding in
      let data_size_encoding = uint16 in
      let full_size = max_encoded_value_size + 2 in
      check_size full_size
      @@ conv
           (fun v ->
             let bytes = Data_encoding.Binary.to_bytes_exn X.value_encoding v in
             let len = Bytes.length bytes in
             let bytes_with_padding =
               Data_encoding.Binary.to_bytes_exn
                 ~buffer_size:max_encoded_value_size
                 X.value_encoding
                 v
             in
             (len, bytes_with_padding))
           (fun (len, bytes_with_padding) ->
             let bytes = Bytes.sub bytes_with_padding 0 len in
             Data_encoding.Binary.of_bytes_exn X.value_encoding bytes)
           (obj2
              (req "size" data_size_encoding)
              (req "value_with_padding" Data_encoding.bytes))

    let init ~max_encoded_value_size node_store_dir skip_list_store_dir :
        t Lwt.t =
      let open Lwt_syntax in
      let ( // ) = Filename.concat in
      let dir_path = node_store_dir // skip_list_store_dir // "cells" in
      let+ () =
        if not (Sys.file_exists dir_path) then
          Lwt_utils_unix.create_dir dir_path
        else return_unit
      in
      let padded_value_encoding =
        value_encoding_with_padding ~max_encoded_value_size
      in
      KVS.init ~lru_size:10 (fun pointer_hash ->
          let pointer_hash_string =
            Data_encoding.Binary.to_string_exn X.hash_encoding pointer_hash
          in
          let filepath = dir_path // pointer_hash_string in
          KVS.layout
            ?encoded_value_size:None
              (* let the padded_value_encoding decide the size. *)
            ~encoding:padded_value_encoding
            ~filepath
            ~eq:Stdlib.( = )
            ~index_of:(fun () -> 0)
            ())
  end

  module Hashes = struct
    type nonrec t = (level, unit, hash list) KVS.t

    let init node_store_dir skip_list_store_dir =
      let open Lwt_syntax in
      let ( // ) = Filename.concat in
      let dir_path = node_store_dir // skip_list_store_dir // "hashes" in
      let+ () =
        if not (Sys.file_exists dir_path) then
          Lwt_utils_unix.create_dir dir_path
        else return_unit
      in
      KVS.init ~lru_size:10 (fun level ->
          let pointer_hash_string =
            Data_encoding.Binary.to_string_exn X.level_encoding level
          in
          let filepath = dir_path // pointer_hash_string in
          KVS.layout
            ~encoding:(Data_encoding.list X.hash_encoding)
            ~filepath
            ~eq:Stdlib.( = )
            ~index_of:(fun () -> 0)
            ())
  end

  (* The main (exposed) content of the module. *)

  type t = {values_store : Values.t; hashes_store : Hashes.t}

  let init node_store_dir skip_list_store_dir ~max_encoded_value_size =
    let open Lwt_syntax in
    let* values_store =
      Values.init node_store_dir skip_list_store_dir ~max_encoded_value_size
    in
    let* hashes_store = Hashes.init node_store_dir skip_list_store_dir in
    return {values_store; hashes_store}

  let insert {values_store; hashes_store} level values =
    let open Lwt_result_syntax in
    let values, hashes =
      List.fold_left
        (fun (values, hashes) (h, v) ->
          (Seq.cons (h, (), v) values, h :: hashes))
        (Seq.empty, [])
        values
    in
    let* () = KVS.write_values ~override:true values_store values in
    Seq.cons (level, (), hashes) Seq.empty
    |> KVS.write_values ~override:true hashes_store

  let find {values_store; hashes_store = _} hash =
    KVS.read_value values_store hash ()

  let remove {values_store; hashes_store} level =
    let open Lwt_result_syntax in
    let* hashes = KVS.read_value hashes_store level () in
    let* () = List.iter_es (KVS.remove_file values_store) hashes in
    KVS.remove_file hashes_store level
end
