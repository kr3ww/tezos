(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Gitlab_ci.Types
open Tezos_ci

let arch_matrix = [("TAGS", ["gcp_arm64"; "gcp_very_high_cpu"])]

let debian_matrix = [("RELEASE", ["unstable"; "bookworm"])]

let ubuntu_matrix = [("RELEASE", ["noble"; "jammy"])]

let rockylinux_matrix = [("RELEASE", ["9.6"])]

let fedora_matrix = [("RELEASE", ["39"; "42"])]

let jobs =
  (* if [arch] is empty then we build for two different architectures
     using emulation. If arch is not empty ( we assume a matrix ), then
     we build using a native runner setting the tag accordingly. In the former
     case, we must also run a merge manifest job *)
  let make_job_base_images ~__POS__ ~name ~matrix ?(arch = []) ~distribution
      ?image_path dockerfile =
    let script =
      Printf.sprintf "scripts/ci/build-base-images.sh %s" dockerfile
    in
    let emulated = List.length arch = 0 in
    let variables =
      [
        ("DISTRIBUTION", distribution);
        ( "IMAGE_PATH",
          if Option.is_none image_path then distribution
          else Option.get image_path );
        ("PLATFORM", if emulated then "linux/amd64,linux/arm64" else "");
      ]
    in
    job_docker_authenticated
      ~__POS__
      ~name
      ~stage:Stages.images
      ~variables
      ~parallel:(Matrix [matrix @ arch])
      ~tag:(if emulated then Gcp_very_high_cpu else Dynamic)
      [script]
  in
  let job_debian_based_images =
    make_job_base_images
      ~__POS__
      ~name:"oc.base-images.debian"
      ~distribution:"debian"
      ~matrix:debian_matrix
      "images/base-images/Dockerfile.debian"
  in
  let job_ubuntu_based_images =
    make_job_base_images
      ~__POS__
      ~name:"oc.base-images.ubuntu"
      ~distribution:"ubuntu"
      ~matrix:ubuntu_matrix
      "images/base-images/Dockerfile.debian"
  in
  let job_fedora_based_images =
    make_job_base_images
      ~__POS__
      ~name:"oc.base-images.fedora"
      ~distribution:"fedora"
      ~matrix:fedora_matrix
      "images/base-images/Dockerfile.rpm"
  in
  let job_rockylinux_based_images =
    make_job_base_images
      ~__POS__
      ~name:"oc.base-images.rockylinux"
      ~distribution:"rockylinux"
      ~image_path:"rockylinux/rockylinux"
      ~matrix:rockylinux_matrix
      "images/base-images/Dockerfile.rpm"
  in
  (* rust images are too slow to build using emulation,
     therefore we spawn two runners and then we merge the
     manifest of these two images. Notice we use a matrix
     for the debian releases and a matrix for the architectures.
     The merge manifest job assume a dependency and only needs
     the release matrix *)
  let job_rust_based_images, job_merge_rust_based_images =
    let images =
      make_job_base_images
        ~__POS__
        ~name:"oc.base-images.rust"
        ~distribution:"debian-rust"
        ~image_path:"debian"
        ~matrix:debian_matrix
        ~arch:arch_matrix
        "images/base-images/Dockerfile.rust"
    in
    let merge =
      job_docker_authenticated
        ~__POS__
        ~name:"oc.base-images-rust.merge"
        ~stage:Stages.images
        ~dependencies:(Dependent [Job images])
        ~parallel:(Matrix [debian_matrix])
        ~variables:[("IMAGE_NAME", "${GCP_REGISTRY}/tezos/tezos/debian-rust")]
        ["scripts/ci/docker-merge-base-images.sh"]
    in
    (images, merge)
  in
  [
    job_debian_based_images;
    job_ubuntu_based_images;
    job_fedora_based_images;
    job_rockylinux_based_images;
    job_rust_based_images;
    job_merge_rust_based_images;
  ]

let child_pipeline =
  Pipeline.register_child
    "base_images"
    ~description:"Build CI base images"
    ~jobs:(job_datadog_pipeline_trace :: jobs)
