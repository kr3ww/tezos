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

(**
   This module provides a functor that defines a data structure for storing the
   cells of the DAL skip list onto disk. At every level, a list of cells with
   their hashes is stored. The store also maintains:

   - A mapping from hashes to values, to allow retrieval of the cell associated
   with a hash. This is useful while constructing a DAL refutation proof.

   - A mapping from levels to hashes, to allow removing data related to a level
   once they cannot be used anymore for refutation games.

   The store only supports storing values with a fixed-size encoding (as it uses
   the {!Key_value_store}). Because the length of skip lists' cells slowly
   increases over time (because of new pointers), a sufficiently large maximum
   size is provided at initialization time; the binary representation of cells
   is padded accordingly before storing them.
*)

type t

(** [init ~node_store_dir ~skip_list_store_dir ~max_encoded_cell_size] returns a
    new skip lists store under the path
    [node_store_dir/skip_list_store_dir]. The [max_encoded_cell_size] parameter
    specifies the extended size of cells once encoded and stored as bytes in the
    key-value store. *)
val init :
  node_store_dir:string ->
  skip_list_store_dir:string ->
  max_encoded_cell_size:int ->
  t Lwt.t

(** [insert store plugin level values] inserts the given list of [values]
    associated to the given [level] in the store. Any existing value is
    overriden. *)
val insert :
  t ->
  (module Dal_plugin.T
     with type Skip_list.hash = 'hash
      and type Skip_list.cell = 'cell) ->
  level:int32 ->
  ('hash * 'cell) list ->
  unit tzresult Lwt.t

(** [find store plugin hash] returns the value associated to [hash] on the store, if
      any. *)
val find :
  t ->
  (module Dal_plugin.T
     with type Skip_list.cell = 'cell
      and type Skip_list.hash = 'hash) ->
  'hash ->
  'cell Error_monad.tzresult Lwt.t

(** [remove store level] removes any data related to [level] from the store. *)
val remove : t -> level:int32 -> (unit, Error_monad.tztrace) result Lwt.t
