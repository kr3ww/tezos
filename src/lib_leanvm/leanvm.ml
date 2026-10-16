(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

type secret_key = Octez_rust_leanvm.secret_key

type public_key = Octez_rust_leanvm.public_key

type signature = Octez_rust_leanvm.signature

type aggregated_proof = Octez_rust_leanvm.aggregated_proof

open Octez_rust_leanvm

let seed_size = 32

let message_size = 32

let secret_key_size = seed_size + 4 + 4

let public_key_size = 32

let signature_size = 1212

(* === XMSS Signature Scheme === *)

let generate_key_pair_opt ~seed ~slot_start ~slot_end =
  octez_leanvm_key_gen_opt seed slot_start slot_end

let generate_key_pair ~seed ~slot_start ~slot_end =
  octez_leanvm_key_gen seed slot_start slot_end

let sign_opt ~slot secret_key message =
  octez_leanvm_sign_opt secret_key message slot

let sign ~slot secret_key message = octez_leanvm_sign secret_key message slot

let verify_b public_key message signature =
  octez_leanvm_verify_b public_key message signature

let verify public_key message signature =
  octez_leanvm_verify public_key message signature

let secret_key_to_bytes sk = octez_leanvm_secret_key_to_bytes sk

let secret_key_from_bytes bytes = octez_leanvm_secret_key_of_bytes bytes

let secret_key_from_bytes_opt bytes = octez_leanvm_secret_key_of_bytes_opt bytes

let secret_key_to_expanded_bytes sk =
  octez_leanvm_secret_key_to_expanded_bytes sk

let secret_key_of_expanded_bytes ~compact ~expanded =
  octez_leanvm_secret_key_of_expanded_bytes compact expanded

let secret_key_to_public_key sk = octez_leanvm_secret_key_to_public_key sk

let public_key_to_bytes pk = octez_leanvm_public_key_to_bytes pk

let public_key_from_bytes bytes = octez_leanvm_public_key_of_bytes bytes

let public_key_from_bytes_opt bytes = octez_leanvm_public_key_of_bytes_opt bytes

let signature_to_bytes sig_ = octez_leanvm_signature_to_bytes sig_

let signature_from_bytes bytes = octez_leanvm_signature_of_bytes bytes

let signature_from_bytes_opt bytes = octez_leanvm_signature_of_bytes_opt bytes

(* === XMSS Aggregate Signature Scheme === *)

let setup_prover () = octez_leanvm_setup_prover ()

let setup_verifier () = octez_leanvm_setup_verifier ()

let aggregate_opt ~children ~raw ~log_inv_rate =
  octez_leanvm_aggregate_opt children raw log_inv_rate

let aggregate ~children ~raw ~log_inv_rate =
  octez_leanvm_aggregate children raw log_inv_rate

let verify_aggregate_b aggregated_proof =
  octez_leanvm_verify_aggregate_b aggregated_proof

let verify_aggregate aggregated_proof =
  octez_leanvm_verify_aggregate aggregated_proof

let claims aggregated_proof =
  Array.to_list (octez_leanvm_aggregated_proof_claims aggregated_proof)

let aggregated_proof_to_bytes agg = octez_leanvm_aggregated_proof_to_bytes agg

let aggregated_proof_from_bytes bytes =
  octez_leanvm_aggregated_proof_of_bytes bytes

let aggregated_proof_from_bytes_opt bytes =
  octez_leanvm_aggregated_proof_of_bytes_opt bytes
