(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* This module defines the jobs of the [ocaml4_build] child
   pipeline.
*)
open Tezos_ci
open Common

let ocaml4_build_packages_image =
  Image.mk_external
    ~image_path:
      "${GCP_REGISTRY}/$CI_PROJECT_NAMESPACE/tezos/oc.build-deps-ocaml4"

let jobs =
  let job_docker_build_ocaml4_dependencies =
    job_docker_authenticated
      ~__POS__
      ~stage:Stages.images
      ~name:"oc.build-deps-ocaml4"
      [
        "./scripts/ci/ocaml4_job/build_ocaml4_dependencies.sh \
         debian-deps-build.Dockerfile";
      ]
  in
  let job_build_ocaml4 =
    job
      ~__POS__
      ~name:"oc.build-ocaml4"
      ~image:ocaml4_build_packages_image
      ~stage:Stages.build
      ~dependencies:(Dependent [Job job_docker_build_ocaml4_dependencies])
      ~retry:Gitlab_ci.Types.{max = 1; when_ = [Stuck_or_timeout_failure]}
      [
        (* This is an hack to enable Cargo networking for jobs in child pipelines.

           There is an weird gotcha with how variables are passed to
           child pipelines. Global variables of the parent pipeline
           are passed to the child pipeline. Inside the child
           pipeline, variables received from the parent pipeline take
           precedence over job-level variables. It's bit strange. So
           to override the default [CARGO_NET_OFFLINE=true], we cannot
           just set it in the job-level variables of this job.

           [enable_sccache] adds the cache directive for [$CI_PROJECT_DIR/_sccache].

           See
           {{:https://docs.gitlab.com/ee/ci/variables/index.html#cicd-variable-precedence}here}
           for more info. *)
        "export BUILDDIR=$(pwd)";
        "export BLST_PORTABLE=true";
        "git fetch -q --tags";
        (* Prepare the building area: copying all files from *)
        (* the dependency image a staging area. This is necessary *)
        (* to build on arm64 where the BUILDDIR is in ram. *)
        "cp -a ./* /root/tezos/";
        "cp -a ./.git /root/tezos/";
        "cd /root/tezos/";
        "export CARGO_NET_OFFLINE=false";
        ". \"$HOME/.cargo/env\"";
        "eval \"$(opam env)\"";
        {|sed -i 's/ocaml_version=[0-9]\+\.[0-9]\+\.[0-9]\+/ocaml_version=4.14.2/' \
         scripts/version.sh|};
        "make octez";
      ]
    |> enable_sccache ~idle_timeout:"0"
  in
  [job_docker_build_ocaml4_dependencies; job_build_ocaml4]

let register ~auto ~description _pipeline_type =
  let pipeline_name = if auto then "ocaml4_auto" else "ocaml4_manual" in
  Pipeline.register_child
    pipeline_name
    ~description
    ~jobs:(job_datadog_pipeline_trace :: jobs)

let child_pipeline_ocaml4 =
  register
    ~description:
      "A child pipeline of 'before_merging' (and thus 'merge_train') building \
       octez with OCaml 4."
    ~auto:false
    OCaml4
