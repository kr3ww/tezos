(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2018 Dynamic Ledger Solutions, Inc. <contact@tezos.com>     *)
(* Copyright (c) 2022 Nomadic Labs <contact@nomadic-labs.com>                *)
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

include Compare.Z

let init = Z.zero

let succ = Z.succ

let pp = Z.pp_print

let encoding_for_storage = Data_encoding.z

let encoding_for_operation = Data_encoding.(check_size 10 n)

let encoding_for_RPCs = Data_encoding.n

let encoding_for_errors = Data_encoding.z

(* on mainnet, global_counter is around 150,000,000 so ~2^27

   Let's reserve numbers on <= 8 bytes for old-semantics counters

   A counter is actually a nonce if it is > 2^65 (actually the first
   9-byte counter is smaller than that because of sizing bits, but it
   doesn't matter) *)

let max_incremental = Z.(pow (of_int 2) 65)

type kind = Incremental | Nonce

let which_kind z = if z <= max_incremental then Incremental else Nonce

module Internal_for_injection = struct
  let of_string s =
    match Z.of_string s with
    | exception _ -> None
    | z -> if z < Z.zero then None else Some z
end

module Internal_for_tests = struct
  let of_int i =
    assert (Compare.Int.(i >= 0)) ;
    Z.of_int i

  let to_int = Z.to_int

  let add c i =
    let c = Z.(add c (of_int i)) in
    assert (c >= Z.zero) ;
    c
end
