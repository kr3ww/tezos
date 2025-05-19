(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* This module defines helpers for jobs and pipelines related to packages (apt, rpm, brew) *)

open Gitlab_ci.Types
open Gitlab_ci.Util
open Tezos_ci

(** {2 Child repositories pipelines} *)

(* types for the repositories pipelines.
   - Release: we run all the release jobs, but no tests
   - Partial: we run only a subset of the tests jobs
   - Full: we run the complete test matrix
*)
type repository_pipeline = Full | Partial | Release

(** Return a tuple (ARCHITECTURES, <archs>) based on the type
    of repository pipeline. *)
let archs_variables pipeline =
  let amd64 = List.map Tezos_ci.arch_to_string_alt [Amd64] in
  let all = List.map Tezos_ci.arch_to_string_alt [Amd64; Arm64] in
  match pipeline with
  | Partial -> [("ARCHITECTURES", String.concat " " amd64)]
  | Full | Release -> [("ARCHITECTURES", String.concat " " all)]

let make_job_build_packages ~__POS__ ~name ~matrix ~script ~dependencies
    ~variables ~image =
  job
    ~__POS__
    ~name
    ~image
    ~stage:Stages.build
    ~variables
    ~parallel:(Matrix matrix)
    ~dependencies
    ~tag:Dynamic
    ~retry:Gitlab_ci.Types.{max = 1; when_ = [Stuck_or_timeout_failure]}
    ~artifacts:(artifacts ["packages/$DISTRIBUTION/$RELEASE"])
    [
      (* This is a hack to enable Cargo networking for jobs in child pipelines.

         Global variables of the parent pipeline
         are passed to the child pipeline. Inside the child
         pipeline, variables received from the parent pipeline take
         precedence over job-level variables. It's bit strange. So
         to override the default [CARGO_NET_OFFLINE=true], we cannot
         just set it in the job-level variables of this job.

         [enable_sccache] adds the cache directive for [$CI_PROJECT_DIR/_sccache].

         See
         {{:https://docs.gitlab.com/ee/ci/variables/index.html#cicd-variable-precedence}here}
         for more info. *)
      "export CARGO_NET_OFFLINE=false";
      script;
    ]
  |> enable_sccache ~idle_timeout:"0"
