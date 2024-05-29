(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2022 DaiLambda, Inc. <contact@dailambda.jp>        *)
(* SPDX-FileCopyrightText: 2024 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

open Tezos_context_sigs.Context

(** V1: using vanilla Data_encoding. Easier to parse by non-OCaml programs
    but less efficient *)
module V1 : sig
  (** Encoding for 32-tree proofs *)
  module Tree32 : PROOF_ENCODING

  (** Encoding for binary tree proofs *)
  module Tree2 : PROOF_ENCODING

  (** Encoding for 32-tree proofs parameterized by hash encoding *)
  module MakeTree32 (Conf : sig
    val hash_encoding : Context_hash.t Data_encoding.t
  end) : PROOF_ENCODING

  (** Encoding for binary tree proofs parameterized by hash encoding *)
  module MakeTree2 (Conf : sig
    val hash_encoding : Context_hash.t Data_encoding.t
  end) : PROOF_ENCODING
end

(** V2 : using Compact_encoding.  Smaller than V1 but more complex parser
    is required. *)
module V2 : sig
  (** Encoding for 32-tree proofs *)
  module Tree32 : PROOF_ENCODING

  (** Encoding for binary tree proofs *)
  module Tree2 : PROOF_ENCODING

  (** Encoding for 32-tree proofs parameterized by hash encoding *)
  module MakeTree32 (Conf : sig
    val hash_encoding : Context_hash.t Data_encoding.t
  end) : PROOF_ENCODING

  (** Encoding for binary tree proofs parameterized by hash encoding *)
  module MakeTree2 (Conf : sig
    val hash_encoding : Context_hash.t Data_encoding.t
  end) : PROOF_ENCODING
end
