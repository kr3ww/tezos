(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** The version of Docker to use. *)
val version : string

(** [docker_release.sh] invocation stating the CI images the Docker
    distribution jobs build FROM, passed explicitly as full references: the
    static [Images.Base_images.alpine_runtime] / [Images.Base_images.alpine_build]
    images. *)
val docker_release_script : string

(** A product whose Rust workspaces may be linked into a shipped binary. *)
type sbom_product = Octez | Etherlink

(** Products whose binaries an image ships, as the space-separated list
    [scripts/ci/generate_dependency_sbom.sh] expects in [SBOM_PRODUCTS]. Jobs
    that create a new tag (build, manifest merge, promote) must set it: a cosign
    attestation is bound to one digest, so each new tag needs its own, and
    [docker_release.sh] and [docker_merge_manifests.sh] fail if it is unset.
    Products outside this repository's Octez images (Etherlink, the smart rollup
    node) call this directly. *)
val sbom_products : sbom_product list -> string

(** [sbom_products] for the Octez image variants. *)
val sbom_products_of_contents :
  [`released | `experimental | `experimental_with_evm] -> string

(** Jobs [oc.docker:$ARCH]. *)
val job_docker :
  [`released | `experimental | `experimental_with_evm] ->
  [`real | `test] ->
  Tezos_ci.Runner.Arch.t ->
  Cacio.job

(** Job [docker:merge_manifests]. *)
val job_docker_merge_manifests :
  [`released | `experimental | `experimental_with_evm] ->
  [`real | `test] ->
  Cacio.job

(** Register Docker build and related jobs. *)
val register : unit -> unit
