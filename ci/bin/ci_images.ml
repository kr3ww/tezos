(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Gitlab_ci.Types
open Gitlab_ci.Util
open Tezos_ci

let arch_matrix = [[("TAGS", ["gcp_very_high_cpu"; "gcp_arm64"])]]

let jobs =
  let make_job_base_images ~__POS__ ~name ?rules ?(variables = []) dockerfile =
    let script =
      Printf.sprintf "scripts/ci/build-base-images.sh %s" dockerfile
    in
    let variables =
      [
        ("DISTRIBUTION", "debian");
        ("IMAGE_PATH", "${GCP_REGISTRY}/tezos/tezos/debian-rust");
        (* we assume the label for the base image is a multi-arch image *)
        ("LABEL", "-${CI_COMMIT_REF_SLUG}");
      ]
      @ variables
    in
    job_docker_authenticated
      ~__POS__
      ~name
      ~stage:Stages.images
      ~variables
      ?rules
      ~tag:Dynamic
      ~parallel:(Matrix arch_matrix)
      [script]
  in
  let job_rust_toolchain_image_unstable =
    let rust_roolchain_changeset =
      Changeset.make
        [
          "images/base-images/Dockerfile.rust"; "scripts/ci/build-base-images.sh";
        ]
    in
    make_job_base_images
      ~__POS__
      ~rules:
        [
          job_rule
            ~changes:(Changeset.encode rust_roolchain_changeset)
            ~when_:On_success
            ();
        ]
      ~variables:[("RELEASE", "unstable$LABEL")]
      ~name:"oc.images.rust-toolchain-unstable"
      "images/rust-toolchain/Dockerfile.rust"
  in
  let job_rust_toolchain_image_bookworm =
    let rust_roolchain_changeset =
      Changeset.make
        [
          "images/base-images/Dockerfile.rust"; "scripts/ci/build-base-images.sh";
        ]
    in
    make_job_base_images
      ~__POS__
      ~rules:
        [
          job_rule
            ~changes:(Changeset.encode rust_roolchain_changeset)
            ~when_:On_success
            ();
        ]
      ~variables:[("RELEASE", "bookworm$LABEL")]
      ~name:"oc.images.rust-toolchain-bookworm"
      "images/rust-toolchain/Dockerfile.rust"
  in
  [job_rust_toolchain_image_bookworm; job_rust_toolchain_image_unstable]

let child_pipeline =
  Pipeline.register_child
    "ci_images"
    ~description:"Build CI images"
    ~jobs:(job_datadog_pipeline_trace :: jobs)
