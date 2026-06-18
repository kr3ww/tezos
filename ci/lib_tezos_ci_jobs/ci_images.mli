(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** CI image builder jobs and image definitions.

    The CI images ([build], [test], [prebuild], etc.) are built by the
    {!builder_amd64} and {!builder_arm64} jobs in the [images] stage.
    The images are defined as external image paths and carry no embedded
    reference to their builder.

    Jobs that use a CI image must explicitly depend on the appropriate
    builder job ({!builder} / {!builder_amd64} / {!builder_arm64}).
    Master-tagged images ({!prebuild_master}, {!build_master},
    {!test_master}) are static and do not require a builder dependency. *)

(** {2 Builder jobs} *)

(** Job building the CI images for [amd64]. *)
val builder_amd64 : Tezos_ci.tezos_job

(** Job building the CI images for [arm64]. *)
val builder_arm64 : Tezos_ci.tezos_job

(** {2 CI images} *)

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

(** {2 Helpers} *)

(** [builder ~arch] is the CI image builder job for [arch]
    ({!builder_amd64} or {!builder_arm64}). Add it as a dependency of any job
    that uses a CI image: via [~needs_legacy] for a Cacio job, or in
    [~dependencies] for a raw {!Tezos_ci.job}. *)
val builder : arch:Tezos_ci.Runner.Arch.t -> Tezos_ci.tezos_job
