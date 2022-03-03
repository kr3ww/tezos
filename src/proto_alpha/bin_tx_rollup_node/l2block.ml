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

open Protocol
open Alpha_context

module Hash =
  Blake2B.Make
    (Base58)
    (struct
      let name = "tx_rollup_l2_block_hash"

      let title = "An tx_rollup L2 block identifier"

      let b58check_prefix = "\016\006\254" (* 53 *)

      let size = None
    end)

let () = Base58.check_encoded_prefix Hash.b58check_encoding "BTx" 53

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

(* let pp fmt {contents; header = {cumulated_size; hash; level}} =
 *   Format.fprintf
 *     fmt
 *     "tx rollup inbox at rollup level %a: %d messages using %d bytes with hash \
 *      %a"
 *     Tx_rollup_level.pp
 *     level
 *     (List.length contents)
 *     cumulated_size
 *     Tx_rollup_inbox.pp_hash
 *     hash *)

let message_result_encoding =
  let open Data_encoding in
  (* FIXME/TORU Dummy value, use actual encoding *)
  conv (fun _ -> ()) (fun () -> Discarded []) unit

let inbox_message_encoding =
  let open Data_encoding in
  conv
    (fun {message; result; context_hash} -> (message, result, context_hash))
    (fun (message, result, context_hash) -> {message; result; context_hash})
    (obj3
       (req "message" Tx_rollup_message.encoding)
       (req "result" message_result_encoding)
       (req "context_hash" Tx_rollup_l2_context_hash.encoding))

let level_encoding =
  let open Data_encoding in
  splitted
    ~json:
      (union
         [
           case
             ~title:"genesis"
             Json_only
             (constant "genesis")
             (function Genesis -> Some () | _ -> None)
             (fun () -> Genesis);
           case
             ~title:"inbox_level"
             Json_only
             Tx_rollup_level.encoding
             (function Rollup_level l -> Some l | _ -> None)
             (fun l -> Rollup_level l);
         ])
    ~binary:
      (conv
         (function
           | Genesis -> -1l | Rollup_level l -> Tx_rollup_level.to_int32 l)
         (function
           | -1l -> Genesis
           | l ->
               let l =
                 WithExceptions.Result.get_ok ~loc:__LOC__
                 @@ Tx_rollup_level.of_int32 l
               in
               Rollup_level l)
         int32)

let level_to_string = function
  | Genesis -> "genesis"
  | Rollup_level l -> Int32.to_string (Tx_rollup_level.to_int32 l)

let header_encoding =
  let open Data_encoding in
  conv
    (fun {level; inbox_hash; tezos_block; predecessor; context} ->
      (level, inbox_hash, tezos_block, predecessor, context))
    (fun (level, inbox_hash, tezos_block, predecessor, context) ->
      {level; inbox_hash; tezos_block; predecessor; context})
    (obj5
       (req "level" level_encoding)
       (req "inbox_hash" Tx_rollup_inbox.hash_encoding)
       (req "tezos_block" Block_hash.encoding)
       (req "predecessor" Hash.encoding)
       (req "context" Tx_rollup_l2_context_hash.encoding))

let inbox_encoding =
  let open Data_encoding in
  conv
    (fun {contents; cumulated_size} -> (contents, cumulated_size))
    (fun (contents, cumulated_size) -> {contents; cumulated_size})
    (obj2
       (req "contents" @@ list inbox_message_encoding)
       (req "cumulated_size" int31))

let encoding =
  let open Data_encoding in
  conv
    (fun {header; inbox} -> (header, inbox))
    (fun (header, inbox) -> {header; inbox})
    (obj2 (req "header" header_encoding) (req "inbox" inbox_encoding))

let to_protocol_contents contents =
  List.map
    (fun {message; _} -> Tx_rollup_message.hash_uncarbonated message)
    contents

let hash_contents contents =
  Tx_rollup_inbox.hash_inbox @@ List.map (fun {message; _} -> message) contents

let inbox_to_protocol_inbox {contents; cumulated_size} =
  Tx_rollup_inbox.
    {
      contents = to_protocol_contents contents;
      cumulated_size;
      hash = hash_contents contents;
    }

let genesis_hash = Hash.zero (* TODO/TORU: change by something else *)

let hash_header h =
  match h.level with
  | Genesis -> h.predecessor
  | Rollup_level _ ->
      Hash.hash_bytes [Data_encoding.Binary.to_bytes_exn header_encoding h]
