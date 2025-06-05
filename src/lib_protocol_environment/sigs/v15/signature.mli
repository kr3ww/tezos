(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2018 Dynamic Ledger Solutions, Inc. <contact@tezos.com>     *)
(* Copyright (c) 2022 Nomadic Labs. <contact@nomadic-labs.com>               *)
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

type public_key_hash

type public_key

type watermark =
  | Block_header of Chain_id.t
  | Endorsement of Chain_id.t
  | Generic_operation
  | Custom of bytes

type signature

type prefix = Bls_prefix of Bytes.t

include
  S.SPLIT_SIGNATURE
    with type Public_key_hash.t = public_key_hash
     and type Public_key.t = public_key
     and type watermark := watermark
     and type prefix := prefix
     and type t = signature

val size : t -> int

val pop_verify : Bls.Public_key.t -> Bytes.t -> bool

module Public_key_hash : sig
  include module type of Public_key_hash

  val of_ed25519 : Ed25519.Public_key_hash.t -> t

  val of_bls : Bls.Public_key_hash.t -> t

  val as_bls_opt : t -> Bls.Public_key_hash.t option

  val of_b58data : Base58.data -> public_key_hash option
end

module Public_key : sig
  include module type of Public_key

  val of_bls : Bls.Public_key.t -> t

  val is_bls : t -> bool

  val as_bls_opt : t -> Bls.Public_key.t option
end

module For_michelson : sig
  val signature_size : t -> int

  val public_key_algo_dependent_size : public_key -> int

  module Gas_costs (S : sig
    type 'a t = private int

    type may_saturate

    val max : 'a t -> 'a t -> 'a t

    val safe_int : int -> may_saturate t

    module Syntax : sig
      val ( + ) : _ t -> _ t -> may_saturate t

      val ( * ) : _ t -> _ t -> may_saturate t

      val ( lsr ) : 'a t -> int -> 'a t
    end
  end) : sig
    val check_signature_cost_bls : int -> S.may_saturate S.t

    val check_signature_cost_from_pk : public_key -> int -> S.may_saturate S.t

    val check_signature_cost_from_pkh :
      public_key_hash -> int -> S.may_saturate S.t

    val max_cost_DECODING_PUBLIC_KEY : S.may_saturate S.t

    val max_cost_B58CHECK_DECODING_PUBLIC_KEY : S.may_saturate S.t

    val max_cost_DECODING_PUBLIC_KEY_HASH : S.may_saturate S.t

    val max_cost_B58CHECK_DECODING_PUBLIC_KEY_HASH : S.may_saturate S.t

    val max_cost_DECODING_SIGNATURE : S.may_saturate S.t

    val max_cost_B58CHECK_DECODING_SIGNATURE : S.may_saturate S.t

    val max_cost_ENCODING_PUBLIC_KEY : S.may_saturate S.t

    val max_cost_B58CHECK_ENCODING_PUBLIC_KEY : S.may_saturate S.t

    val max_cost_ENCODING_PUBLIC_KEY_HASH : S.may_saturate S.t

    val max_cost_B58CHECK_ENCODING_PUBLIC_KEY_HASH : S.may_saturate S.t

    val max_cost_ENCODING_SIGNATURE : S.may_saturate S.t

    val max_cost_B58CHECK_ENCODING_SIGNATURE : S.may_saturate S.t
  end
end

module Path_public_key_hash : sig
  val to_path : public_key_hash -> string list -> string list

  val of_path : string list -> public_key_hash option

  val path_length : int
end
