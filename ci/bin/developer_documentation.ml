(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Common
open Tezos_ci

let jobs : tezos_job list =
  let job_odoc = Documentation.job_odoc () in
  (* Not using static executables to avoid adding a job for building these static binaries. *)
  let job_manuals =
    Documentation.job_manuals ~use_static_executables:false ()
  in
  let job_docgen = Documentation.job_docgen () in
  let job_build_all =
    Documentation.job_build_all ~job_odoc ~job_manuals ~job_docgen ()
  in
  let job_publish_documentation : tezos_job =
    Documentation.job_publish_documentation ~job_build_all ()
  in
  [
    Common.job_datadog_pipeline_trace;
    job_odoc;
    job_manuals;
    job_docgen;
    job_build_all;
    job_publish_documentation;
  ]
