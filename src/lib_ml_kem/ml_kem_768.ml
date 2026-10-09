(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

open Octez_libcrux_ml_dsa

type secret_key = ml_kem768_secret_key

let public_key_size = 1184

let ciphertext_size = 1088

let shared_secret_size = 32

let key_gen_randomness_size = 64

let encapsulation_randomness_size = 32

let generate_key_pair ~seed = octez_libcrux_ml_kem_768_generate seed

let encapsulate ~randomness public_key =
  octez_libcrux_ml_kem_768_encapsulate public_key randomness

let decapsulate secret_key ciphertext =
  octez_libcrux_ml_kem_768_decapsulate secret_key ciphertext

let destroy secret_key = octez_libcrux_ml_kem_768_destroy secret_key
