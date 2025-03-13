(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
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

type block = {
  number : Ethereum_types.quantity;
  hash : Ethereum_types.block_hash;
  timestamp : Ethereum_types.quantity;
  parent_hash : Ethereum_types.block_hash;
}

let decode_block_hash = Ethereum_types.decode_block_hash

let genesis_parent_hash = Ethereum_types.Block_hash (Hex (String.make 64 'f'))

let block_from_rlp bytes =
  match Rlp.decode bytes with
  | Ok (Rlp.List [Value number; Value hash; Value timestamp; Value parent_hash])
    ->
      let number = Ethereum_types.Qty (Helpers.decode_z_le number) in
      let hash = Ethereum_types.decode_block_hash hash in
      let parent = Ethereum_types.decode_block_hash parent_hash in
      let timestamp = Ethereum_types.Qty (Helpers.decode_z_le timestamp) in
      {number; hash; timestamp; parent_hash = parent}
  | _ -> raise (Invalid_argument "Expected a List of 4 elements")
