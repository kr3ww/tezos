(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* hadolint *)
let job_hadolint =
  Tezos_ci.job
    ~__POS__
    ~allow_failure:Yes
    ~name:"hadolint"
    ~image:Common.Images.hadolint
    ~stage:Common.Stages.lint
    ["hadolint ./images_base/ci-docker/Dockerfile"]

let jobs () = [Common.job_datadog_pipeline_trace; job_hadolint]
