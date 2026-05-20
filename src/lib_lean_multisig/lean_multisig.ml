(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

type secret_key = Octez_rust_lean_multisig.secret_key

type public_key = Octez_rust_lean_multisig.public_key

type signature = Octez_rust_lean_multisig.signature

type aggregated_proof = Octez_rust_lean_multisig.aggregated_proof

open Octez_rust_lean_multisig

let seed_size = 20

let message_size = 32

let secret_key_size = seed_size + 4 + 4

let public_key_size = 31

let signature_size = 2322

(* === XMSS Signature Scheme === *)

let generate_key_pair_opt ~seed ~slot_start ~slot_end =
  octez_lean_multisig_key_gen_opt seed slot_start slot_end

let generate_key_pair ~seed ~slot_start ~slot_end =
  octez_lean_multisig_key_gen seed slot_start slot_end

let sign_opt ~slot secret_key message =
  octez_lean_multisig_sign_opt secret_key message slot

let sign ~slot secret_key message =
  octez_lean_multisig_sign secret_key message slot

let verify_b ~slot public_key message signature =
  octez_lean_multisig_verify_b public_key message slot signature

let verify ~slot public_key message signature =
  octez_lean_multisig_verify public_key message slot signature

let secret_key_to_bytes sk = octez_lean_multisig_secret_key_to_bytes sk

let secret_key_from_bytes bytes = octez_lean_multisig_secret_key_of_bytes bytes

let secret_key_from_bytes_opt bytes =
  octez_lean_multisig_secret_key_of_bytes_opt bytes

let public_key_to_bytes pk = octez_lean_multisig_public_key_to_bytes pk

let public_key_from_bytes bytes = octez_lean_multisig_public_key_of_bytes bytes

let public_key_from_bytes_opt bytes =
  octez_lean_multisig_public_key_of_bytes_opt bytes

let signature_to_bytes sig_ = octez_lean_multisig_signature_to_bytes sig_

let signature_from_bytes bytes = octez_lean_multisig_signature_of_bytes bytes

let signature_from_bytes_opt bytes =
  octez_lean_multisig_signature_of_bytes_opt bytes

(* === XMSS Aggregate Signature Scheme === *)

let setup_prover () = octez_lean_multisig_setup_prover ()

let setup_verifier () = octez_lean_multisig_setup_verifier ()

let aggregate_opt ~children ~raw ~message ~slot ~log_inv_rate =
  octez_lean_multisig_aggregate_opt children raw message slot log_inv_rate

let aggregate ~children ~raw ~message ~slot ~log_inv_rate =
  octez_lean_multisig_aggregate children raw message slot log_inv_rate

let verify_aggregate_b ~slot pubkeys ~message aggregated_proof =
  octez_lean_multisig_verify_aggregate_b pubkeys aggregated_proof message slot

let verify_aggregate ~slot pubkeys ~message aggregated_proof =
  octez_lean_multisig_verify_aggregate pubkeys aggregated_proof message slot

let aggregated_proof_to_bytes agg =
  octez_lean_multisig_aggregated_proof_to_bytes agg

let aggregated_proof_from_bytes bytes =
  octez_lean_multisig_aggregated_proof_of_bytes bytes

let aggregated_proof_from_bytes_opt bytes =
  octez_lean_multisig_aggregated_proof_of_bytes_opt bytes
