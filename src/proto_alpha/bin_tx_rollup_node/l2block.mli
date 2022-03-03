(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2022 Nomadic Labs, <contact@nomadic-labs.com>               *)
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

(** TODO/TORU: Documentation *)

open Protocol
open Alpha_context

module Hash : S.HASH

type hash = Hash.t

type level = Genesis | Rollup_level of Tx_rollup_level.t

type message_result =
  | Interpreted of Tx_rollup_l2_apply.Message_result.t
  | Discarded of tztrace

type inbox_message = {
  message : Tx_rollup_message.t;
  result : message_result;
  context_hash : Tx_rollup_l2_context_hash.t;
}

type header = {
  level : level;
  inbox_hash : Tx_rollup_inbox.hash;
  tezos_block : Block_hash.t;
  predecessor : hash;
  context : Tx_rollup_l2_context_hash.t;
}

type inbox = {contents : inbox_message list; cumulated_size : int}

type t = {header : header; inbox : inbox}

val inbox_message_encoding : inbox_message Data_encoding.t

val level_encoding : level Data_encoding.t

val level_to_string : level -> string

val header_encoding : header Data_encoding.t

val inbox_encoding : inbox Data_encoding.t

val encoding : t Data_encoding.t

val hash_contents : inbox_message list -> Tx_rollup_inbox.hash

val inbox_to_protocol_inbox : inbox -> Tx_rollup_inbox.t

val genesis_hash : hash

val hash_header : header -> hash
