(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* This module defines the CI image builder jobs and the CI image paths.

   The builder jobs ([builder_amd64], [builder_arm64]) create the CI Docker
   images (build, test, runtime, etc.) used by most jobs in the Octez CI
   pipelines, and publish the [ci_image_tag.env] dotenv artifact.

   The images themselves are defined as {e external} ([Image.mk_external]):
   they carry no embedded reference to their builder. Jobs that use a CI image
   must therefore depend on the appropriate builder ([builder] / [builder_amd64]
   / [builder_arm64]) explicitly at their call site. Master-tagged images
   ([prebuild_master], [build_master], [test_master]) are static and require no
   builder. *)

open Gitlab_ci.Util
open Tezos_ci

(** {2 Builder jobs} *)

(* The job that builds the CI images for a given architecture.

   This mirrors the job formerly defined as [job_docker_ci] inside
   [Tezos_ci.Images.CI]: the [amd64] and [arm64] builders share the same
   definition and both run [./images/ci_create_ci_images.sh], producing the
   [ci_image_tag.env] dotenv consumed by every job using a CI image. *)
let job_docker_ci arch ?storage () =
  let variables =
    Some
      [("ARCH", Runner.Arch.show_uniform arch); ("GCLOUD_VERSION", "543.0.0")]
  in
  let retry =
    match arch with
    | Runner.Arch.Amd64 -> None
    (* We're currently seeing flakiness in the arm64 jobs. *)
    | Arm64 -> Some {Gitlab_ci.Types.max = 1; when_ = [Runner_system_failure]}
  in
  job_docker_authenticated
    ?variables
    ?retry
    ~__POS__
    ~arch
    ?storage
    ~stage:Stages.images
    ~timeout:(Gitlab_ci.Types.Minutes 90)
    ~name:("oc.docker:ci:" ^ Runner.Arch.show_uniform arch)
    ~description:
      ("Build internal CI images for " ^ Runner.Arch.show_uniform arch)
    ~ci_docker_hub:false
    ~artifacts:(artifacts ~reports:(reports ~dotenv:"ci_image_tag.env" ()) [])
    ["./images/ci_create_ci_images.sh"]

let builder_amd64 : tezos_job = job_docker_ci Amd64 ()

let builder_arm64 : tezos_job = job_docker_ci Arm64 ~storage:Ramfs ()

(** {2 CI images (external)} *)

let mk_ci_image image_path = Image.mk_external ~image_path

let monitoring = mk_ci_image "${ci_image_name}/monitoring:${ci_image_tag}"

let prebuild = mk_ci_image "${ci_image_name}/prebuild:${ci_image_tag}"

let build = mk_ci_image "${ci_image_name}/build:${ci_image_tag}"

let test = mk_ci_image "${ci_image_name}/test:${ci_image_tag}"

let e2etest = mk_ci_image "${ci_image_name}/e2etest:${ci_image_tag}"

let release_page = mk_ci_image "${ci_image_name}/release-page:${ci_image_tag}"

(** {2 Master-tagged images (static)} *)

(* Static images from the protected registry, used by [sanity] jobs. *)
let mk_ci_image_master name =
  mk_ci_image
    ("${GCP_PROTECTED_REGISTRY}/tezos/tezos/ci/" ^ name ^ ":amd64--master")

let prebuild_master = mk_ci_image_master "prebuild"

let build_master = mk_ci_image_master "build"

let test_master = mk_ci_image_master "test"

(** {2 Helpers} *)

let builder ~arch =
  match arch with Runner.Arch.Amd64 -> builder_amd64 | Arm64 -> builder_arm64
