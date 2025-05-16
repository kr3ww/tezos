(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Common
open Tezos_ci

let jobs : tezos_job list =
  [Common.job_datadog_pipeline_trace; Documentation.job_odoc ()]
