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
   cells of the DAL skip list into disk. At every level, a list of cells with
   their hashes are inserted. The store maintains a double entry:

   - A mapping from hashes to values, to allow retrieval of the cell associated
   with a hash. This is usefull while constructing a DAL refutation proof;

   - A mapping from levels to hashes, to allow removing data related to a level
   once they cannot be used anymore for refutation games.

   The store only supports storing values with a fixed-size encoding (as it uses
   the {!Key_value_store}). Because the length of skip lists' cells slowly
   increases over time (because of new pointer), we define a sufficiently large
   maximum size and pad the binary representation of cells before storing them.
*)

module type S = sig
  type t

  type level

  type hash

  type value

  (** [init node_store_dir skip_list_store_dir ~max_encoded_value_size] returns
      a new skip lists store under the path
      [node_store_dir/skip_list_store_dir]. The value [max_encoded_value_size]
      allows to specify the max size of cells, when encoded in binary, we want
      to support. Attempting to add a value that doesn't in that size once
      encoded will raise an exception. *)
  val init : string -> string -> max_encoded_value_size:int -> t Lwt.t

  (** [insert store level values ] insert the given list of [values] with the
      given [level] in the store. Any existing value is overriden. *)
  val insert : t -> level -> (hash * value) list -> unit tzresult Lwt.t

  (** [find store hash] returns the value associated to [hash] on the store, if
      any. *)
  val find : t -> hash -> value tzresult Lwt.t

  (** [remove store level] removes any data related to [level] from the store. *)
  val remove : t -> level -> unit tzresult Lwt.t
end

module type ARG = sig
  type hash

  type value

  type level

  (* encodings may be of variable length *)
  val value_encoding : value Data_encoding.t

  val hash_encoding : hash Data_encoding.t

  val level_encoding : level Data_encoding.t
end

module Make (X : ARG) :
  S with type value = X.value and type hash = X.hash and type level = X.level
