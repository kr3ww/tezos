(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* CI image builder jobs and image definitions.

   The CI images (build, test, runtime, etc.) are built by the
   [builder_amd64] and [builder_arm64] jobs in the [images] stage.

   Images are defined as external (just image paths). Jobs that use
   CI images must add the appropriate builder as an explicit dependency
   via [~image_builder_deps:[Ci_images.builder_amd64]]. *)

(** {1 Builder jobs} *)

let builder_amd64 = Tezos_ci.Images.CI.job_docker_ci Amd64 ()

let builder_arm64 = Tezos_ci.Images.CI.job_docker_ci Arm64 ~storage:Ramfs ()

(** {1 CI images} *)

let mk_ci_image name =
  Tezos_ci.Image.mk_external
    ~image_path:("${ci_image_name}/" ^ name ^ ":${ci_image_tag}")

let runtime = mk_ci_image "runtime"

let monitoring = mk_ci_image "monitoring"

let prebuild = mk_ci_image "prebuild"

let build = mk_ci_image "build"

let test = mk_ci_image "test"

let e2etest = mk_ci_image "e2etest"

let release_page = mk_ci_image "release-page"

(** {1 Master-tagged images (static, no builder dependency needed)} *)

let mk_ci_image_master name =
  Tezos_ci.Image.mk_external
    ~image_path:
      ("${GCP_PROTECTED_REGISTRY}/tezos/tezos/ci/" ^ name ^ ":amd64--master")

let prebuild_master = mk_ci_image_master "prebuild"

let build_master = mk_ci_image_master "build"

let test_master = mk_ci_image_master "test"
