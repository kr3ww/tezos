(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** CI image builder jobs and image definitions.

    The CI images (build, test, runtime, etc.) are built by the
    [builder_amd64] and [builder_arm64] jobs in the [images] stage.

    Jobs that use CI images must add the appropriate builder as an
    explicit dependency via
    [~image_builder_deps:\[Ci_images.builder_amd64\]].

    Master-tagged images ([build_master], [test_master],
    [prebuild_master]) are static and do not require a builder
    dependency. *)

(** {2 Builder jobs} *)

val builder_amd64 : Tezos_ci.tezos_job

val builder_arm64 : Tezos_ci.tezos_job

(** {2 CI images} *)

val runtime : Tezos_ci.Image.t

val monitoring : Tezos_ci.Image.t

val prebuild : Tezos_ci.Image.t

val build : Tezos_ci.Image.t

val test : Tezos_ci.Image.t

val e2etest : Tezos_ci.Image.t

val release_page : Tezos_ci.Image.t

(** {2 Master-tagged images (static)} *)

val prebuild_master : Tezos_ci.Image.t

val build_master : Tezos_ci.Image.t

val test_master : Tezos_ci.Image.t
