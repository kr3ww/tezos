(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* This module defines the jobs of the [master_branch] pipeline.

   This pipeline runs for each merge on the [master] branch. To goal
   of this pipeline is to publish artifacts for the development
   version of Octez, including:

   - docker images,
   - static binaries, and
   - documentation. *)

open Common
open Gitlab_ci.Util
open Tezos_ci

let jobs =
  (* Like in the {!Schedule_extended_test} variant of
     {!Code_verification} pipelines, we'd like to run as many jobs as
     possible in [master_branch] pipelines. Therefore, the default
     [when_] should be [Always] for jobs without dependencies.

     [changes:] clauses can be used on [master_branch] pipelines. In
     push pipelines like this one, [changes:]-clauses match against
     the diff of the branch's [HEAD] between two pushes. That is, the
     the difference between the previous state and the new state of
     the branch. In the case of the [master] branch, this is just the
     contents of the most recently merged MR. For more info on
     [changes:] in different pipelines, see
     {{:https://docs.gitlab.com/ee/ci/jobs/job_troubleshooting.html#jobs-or-pipelines-run-unexpectedly-when-using-changes}
     GitLab Docs: Jobs or pipelines run unexpectedly when using changes}. *)
  let rules_always = [job_rule ~when_:Always ()] in
  let job_docker_amd64_experimental : tezos_job =
    job_docker_build ~__POS__ ~rules:rules_always ~arch:Amd64 Experimental
  in
  (* let job_docker_merge_manifests = *)
  (*   job_docker_merge_manifests *)
  (*     ~__POS__ *)
  (*     ~ci_docker_hub:true *)
  (*     ~job_docker_amd64:job_docker_amd64_experimental *)
  (* in *)
  let job_static_x86_64 =
    job_build_static_binaries ~__POS__ ~arch:Amd64 ~rules:rules_always ()
  in
  (* Smart Rollup: Kernel SDK

     See [src/kernel_sdk/RELEASE.md] for more information. *)
  let job_publish_kernel_sdk : tezos_job =
    job
      ~__POS__
      ~name:"publish_kernel_sdk"
      ~image:Images.rust_toolchain
      ~stage:Stages.manual
      ~rules:[job_rule ~when_:Manual ()]
      ~interruptible:false
      [
        "make -f kernels.mk publish-sdk-deps";
        (* Manually set SSL_CERT_DIR as default setting points to empty dir *)
        "SSL_CERT_DIR=/etc/ssl/certs CC=clang make -f kernels.mk publish-sdk";
      ]
    |> enable_cargo_cache |> enable_sccache
  in
  [
    (* Stage: build *)
    job_static_x86_64;
    job_docker_amd64_experimental;
    (* (\* Stage: prepare_release *\) *)
    (* job_docker_merge_manifests; *)
    (* Stage: manual *)
    job_publish_kernel_sdk;
  ]
