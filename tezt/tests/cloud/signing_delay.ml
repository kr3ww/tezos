(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

(* Utility module for experimental baker variables in cloud tests *)

open Tezt_wrapper.Base

(* Environment variable names for experimental baker features *)
let signing_delay_env_var = "TEZOS_SIGN_DELAY_I_KNOW_WHAT_I_AM_DOING"

let fixed_seed_env_var = "TEZOS_CLIENT_FIXED_RANDOM_SEED"

(* Helper to add signing delay range to environment *)
let signing_delay_env min max env =
  String_map.add signing_delay_env_var (Format.sprintf "%f,%f" min max) env

(* Helper to add fixed random seed to environment *)
let fixed_seed_env seed env =
  String_map.add fixed_seed_env_var (string_of_int seed) env
