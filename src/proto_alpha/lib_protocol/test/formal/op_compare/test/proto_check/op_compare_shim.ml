(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(** Op_compare_shim — Bridge between [Operation_repr.operation_weight] and
    the Rocq-extracted [Op_compare.operation_weight].

    Provides:
      - {!to_model}           : convert a concrete protocol weight to the
                                abstract model type
      - {!comparison_to_int}  : map model [comparison] to an [int] in [-1;0;1]
      - {!model_compare}      : wrap [Op_compare.compare_weight] to return [int]

    Intended use in a QCheck PBT harness:
      1. Generate a pair of [packed_operation] values.
      2. Compute [Operation_repr.compare_operation_weight w1 w2] (protocol).
      3. Compute [model_compare w1 w2] (model).
      4. Assert both return the same sign.

    Compilation notes
    -----------------
    This file must be compiled in a dune library together with:
      - the extracted file [extraction/op_compare.ml]  (module Op_compare)
      - [tezos-protocol-alpha] or equivalent for [Operation_repr]
      - [zarith] for [Q] and [Z]
      - [class_group_vdf] for [Vdf]

    See [FILES.md] for the planned dune setup. *)

(* ------------------------------------------------------------------ *)
(* Byte helpers                                                         *)
(* ------------------------------------------------------------------ *)

(** Convert [bytes] to a list of byte values (0–255). *)
let bytes_to_int_list (b : bytes) : int list =
  List.init (Bytes.length b) (fun i -> Char.code (Bytes.get b i))

(** Encode a [Signature.Public_key_hash.t] to its canonical binary
    representation (tag byte + 20 raw bytes) as an int list. *)
let pkh_to_int_list (pkh : Signature.Public_key_hash.t) : int list =
  bytes_to_int_list
    (Data_encoding.Binary.to_bytes_exn Signature.Public_key_hash.encoding pkh)

(** Encode an [Ed25519.Public_key_hash.t] the same way. *)
let ed25519_pkh_to_int_list (pkh : Ed25519.Public_key_hash.t) : int list =
  bytes_to_int_list
    (Data_encoding.Binary.to_bytes_exn Ed25519.Public_key_hash.encoding pkh)

(** Encode a [Block_hash.t] to a 32-byte int list. *)
let block_hash_to_int_list (h : Block_hash.t) : int list =
  bytes_to_int_list (Block_hash.to_bytes h)

(** Encode a VDF solution to the result bytes as an int list.
    [Seed_repr.compare_vdf_solution] only compares by [result]; the proof is
    irrelevant for ordering, so we drop it here.  The model likewise only
    compares [result_bytes] (single-field [OW_vdf_revelation]). *)
let vdf_to_result_int_list (solution : Seed_repr.vdf_solution) : int list =
  let result, _proof = solution in
  bytes_to_int_list (Vdf.result_to_bytes result)

(* ------------------------------------------------------------------ *)
(* Main conversion                                                      *)
(* ------------------------------------------------------------------ *)

(** Convert a concrete [Operation_repr.operation_weight] to the abstract
    [Op_compare.operation_weight] expected by the extracted model.

    Mapping of field types:
      - [int32] level / period  → [int]  via [Int32.to_int]
      - [int]   round / slot    → [int]  (identity)
      - [Q.t]   fee/gas ratio   → [(int * int)] via [(Q.num, Q.den)];
                                  cross-multiplication in the model
                                  preserves the comparison.
      - [Signature.Public_key_hash.t] → [int list] canonical bytes
      - [Ed25519.Public_key_hash.t]   → [int list] canonical bytes
      - [Block_hash.t]                → [int list] 32 bytes
      - [Seed_repr.vdf_solution]      → [(int list * int list)]
                                        (result bytes, proof bytes) *)
let to_model (w : Operation_repr.operation_weight) : Op_compare.operation_weight
    =
  let open Operation_repr in
  match w with
  | W (Consensus, Weight_preattestation {round = {level; round}; slot}) ->
      Op_compare.OW_preattestation (Int32.to_int level, round, slot)
  | W (Consensus, Weight_attestation {round_infos = {level; round}; slot; dal_weight})
    ->
      Op_compare.OW_attestation (Int32.to_int level, round, slot, dal_weight)
  | W (Consensus, Weight_attestations_aggregate {round = {level; round}; committee})
    ->
      Op_compare.OW_aggregate (Int32.to_int level, round, committee)
  | W (Voting, Weight_proposals (period, source)) ->
      Op_compare.OW_proposals (Int32.to_int period, pkh_to_int_list source)
  | W (Voting, Weight_ballot (period, source)) ->
      Op_compare.OW_ballot (Int32.to_int period, pkh_to_int_list source)
  | W (Anonymous, Weight_double_consensus_operation {level; round}) ->
      Op_compare.OW_double_consensus (Int32.to_int level, round)
  | W (Anonymous, Weight_double_baking {round = {level; round}; bh_hash}) ->
      Op_compare.OW_double_baking
        (Int32.to_int level, round, block_hash_to_int_list bh_hash)
  | W (Anonymous, Weight_dal_entrapment_evidence {level; weight}) ->
      Op_compare.OW_dal_entrapment (Int32.to_int level, weight)
  | W (Anonymous, Weight_vdf_revelation solution) ->
      Op_compare.OW_vdf_revelation (vdf_to_result_int_list solution)
  | W (Anonymous, Weight_seed_nonce_revelation level) ->
      Op_compare.OW_seed_nonce (Int32.to_int level)
  | W (Anonymous, Weight_activate_account pkh) ->
      Op_compare.OW_activate_account (ed25519_pkh_to_int_list pkh)
  | W (Anonymous, Weight_drain_delegate pkh) ->
      Op_compare.OW_drain_delegate (pkh_to_int_list pkh)
  | W (Manager, Weight_manager (q, source)) ->
      (* Q.num / Q.den preserves the fee/gas ratio exactly.
         The model compares fee1 * eff(gas2) vs fee2 * eff(gas1), which
         is equivalent to Q.compare for positive numerators/denominators. *)
      Op_compare.OW_manager
        (Z.to_int (Q.num q), Z.to_int (Q.den q), pkh_to_int_list source)
  | W (Noop, Weight_noop) -> Op_compare.OW_noop

(* ------------------------------------------------------------------ *)
(* Comparison helpers                                                   *)
(* ------------------------------------------------------------------ *)

(** Convert a model [comparison] to the [-1 | 0 | 1] convention. *)
let comparison_to_int : Op_compare.comparison -> int = function
  | Op_compare.Lt -> -1
  | Op_compare.Eq -> 0
  | Op_compare.Gt -> 1

(** Compare two concrete weights via the extracted model.
    Returns an [int] with the same sign convention as
    [Operation_repr.compare_operation_weight]. *)
let model_compare
    (w1 : Operation_repr.operation_weight)
    (w2 : Operation_repr.operation_weight) : int =
  comparison_to_int (Op_compare.compare_weight (to_model w1) (to_model w2))
