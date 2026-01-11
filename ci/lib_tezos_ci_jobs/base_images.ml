(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Gitlab_ci.Types
open Gitlab_ci.Util
open Tezos_ci

module Distros = struct
  type flavor = Debian | Ubuntu | Fedora | Rockylinux

  let flavor_releases = function
    | Debian -> ["bookworm"; "trixie"; "unstable"]
    | Ubuntu -> ["noble"; "jammy"; "plucky"] (* TODO use YY.MM *)
    | Fedora -> ["39"; "41"; "42"]
    | Rockylinux -> ["9.3"; "9.6"; "10.0"]
  (* TODO 9 and 10 *)

  type distro = {flavor : flavor; release : string}

  let distro flavor release = {flavor; release}

  let distros =
    let flavor_distros flavor =
      List.map (distro flavor) (flavor_releases flavor)
    in
    List.concat_map flavor_distros [Debian; Ubuntu; Fedora; Rockylinux]
end

(* TODO mv it to [tezos_ci] *)
module Images_new = struct
  type platform = Multi | Amd64 | Arm64

  let string_of_platform = function
    | Multi -> "linux/amd64,linux/arm64"
    | Amd64 -> "linux/amd64"
    | Arm64 -> "linux/arm64"

  type compilation = Emulated | Native

  let compilation_mode = function Multi -> Emulated | Amd64 | Arm64 -> Native

  type registry = Docker_hub | Gcp
  (* | Gcp_protected (* maybe all images in protected registry? *) *)

  (* Distinction made to avoid having longer names in our own registry. IMO would be simpler to consider that for upstream image, we use internally the same image name as the Docker Hub's. *)
  type image_name =
    | Image of string (* e.g. ['debian'] *)
    | Org_image of string * string (* e.g. ['datadog/ci`] *)

  let string_of_image_name = function
    | Image s -> s
    | Org_image (org, i) -> org ^ "/" ^ i

  type generic_image = {
    registry : registry;
    image_name : image_name;
    image_tag : string;
    platform : platform;
  }

  let generic_image registry image_name ?(image_tag = "latest") platform =
    {registry; image_name; image_tag; platform}

  type upstream_image = {image_name : image_name; image_tag : string}

  let upstream_image image_name image_tag = {image_name; image_tag}

  let generic_image_of_upstream_image {image_name; image_tag} =
    generic_image Docker_hub image_name ~image_tag Multi

  type internal_image = {
    (* protected : bool; *)
    (* useless if all images in protected registry *)
    image_name : image_name;
    image_tag : string; (* version? *)
    platform : platform;
  }

  let internal_image image_name image_tag platform =
    {image_name; image_tag; platform}

  let generic_image_of_internal_image
      {(*protected;*) image_name; image_tag; platform} =
    generic_image
      (*if protected then Gcp_protected else Gcp*)
      Gcp
      image_name
      ~image_tag
      platform

  type image = Upstream of upstream_image | Internal of internal_image

  type dependent_image = {
    produced_image : internal_image;
    base_image : image;
    dockerfile : string;
  }

  let name_of_dependent_image dependent_image =
    (dependent_image.produced_image.image_name |> string_of_image_name)
    ^ "-" ^ dependent_image.produced_image.image_tag
end

(* temp open *)
open Distros
open Images_new

let distro_dependent_image distro =
  let image_tag = distro.release in
  let image_name =
    match distro.flavor with
    | Debian -> Image "debian"
    | Ubuntu -> Image "ubuntu"
    | Fedora -> Image "fedora"
    | Rockylinux -> Org_image ("rockylinux", "rockylinux")
  in
  {
    base_image = Upstream (upstream_image image_name image_tag);
    produced_image = internal_image image_name image_tag Multi;
    dockerfile =
      (match distro.flavor with
      | Debian | Ubuntu -> "images/base-images/Dockerfile.debian"
      | Fedora | Rockylinux -> "images/base-images/Dockerfile.rpm");
  }

(* TODO *)
let job_dependent_image ~__POS__ dependent_image =
  job_docker_authenticated
    ~__POS__
    ~name:("images." ^ name_of_dependent_image dependent_image)
    ~stage:Stages.images
    ~rules:
      [
        (let changes =
           Changeset.make [dependent_image.dockerfile] |> Changeset.encode
         in
         job_rule ~changes ~when_:On_success ());
      ]
    ~tag:Gcp_very_high_cpu
    [
      Printf.sprintf
        "scripts/ci/build-distro-images.sh %s"
        dependent_image.dockerfile;
    ]

let distros_jobs =
  List.map
    (Fun.compose (job_dependent_image ~__POS__) distro_dependent_image)
    Distros.distros

(* type linux_distro = {family : string; flavor : string; release : string} *)

type debian_family

type rpm_family

type _ flavor =
  (* Debian Flavors *)
  | Debian : debian_family flavor
  | Ubuntu : debian_family flavor
  (* RPM Flavors *)
  | Fedora : rpm_family flavor
  | Rockylinux : rpm_family flavor

let string_of_flavor (type a) (flavor : a flavor) =
  match flavor with
  | Debian -> "debian"
  | Ubuntu -> "ubuntu"
  | Fedora -> "fedora"
  | Rockylinux -> "rockylinux"

let debian_releases = ["unstable"; "bookworm"; "trixie"]

let ubuntu_releases = ["noble"; "jammy"; "plucky"]

let rockylinux_releases = ["9.3"; "9.6"; "10.0"]

let fedora_releases = ["39"; "41"; "42"]

let flavor_releases (type a) (flavor : a flavor) =
  match flavor with
  | Debian -> debian_releases
  | Ubuntu -> ubuntu_releases
  | Fedora -> fedora_releases
  | Rockylinux -> rockylinux_releases

type 'a flavor_distros = {flavor : 'a flavor; releases : string list}

let flavor_distros flavor = {flavor; releases = flavor_releases flavor}

let debian_distros = flavor_distros Debian

let ubuntu_distros = flavor_distros Ubuntu

let fedora_distros = flavor_distros Fedora

let rockylinux_distros = flavor_distros Rockylinux

type 'a flavor_images = {
  registry : string option; (* if [None], Docker Hub *)
  image_name : string;
  image_tags : string list;
  dockerfile : string;
}

let flavor_images_of_flavor_distros (type a) {flavor : a flavor; releases} =
  {
    registry = None;
    (* Docker Hub *)
    image_name =
      (match flavor with
      | Debian -> "debian"
      | Ubuntu -> "ubuntu"
      | Fedora -> "fedora"
      | Rockylinux -> "rockylinux/rockylinux");
    image_tags = releases;
    dockerfile =
      (match flavor with
      | Debian | Ubuntu -> "images/base-images/Dockerfile.debian"
      | Fedora | Rockylinux -> "images/base-images/Dockerfile.rpm");
  }

let debian_images = flavor_images_of_flavor_distros debian_distros

let ubuntu_images = flavor_images_of_flavor_distros ubuntu_distros

let fedora_images = flavor_images_of_flavor_distros fedora_distros

let rockylinux_images = flavor_images_of_flavor_distros rockylinux_distros

let release_envvar = "RELEASE"

let make_job_distro_images (type a) ~__POS__ ~version
    (distro_images : a flavor_images) =
  let variables =
    [("IMAGE_NAME", distro_images.image_name); ("VERSION", version)]
  in

  job_docker_authenticated
    ~__POS__
    ~name:(Format.asprintf "oc.base-images.%s" distro_images.image_name)
    ~stage:Stages.images
    ~variables
    ~rules:
      [
        (let changes =
           Changeset.make [distro_images.dockerfile] |> Changeset.encode
         in
         job_rule ~changes ~when_:On_success ());
        job_rule ~if_:Rules.force_rebuild ~when_:On_success ();
      ]
    ~parallel:(Matrix [[(release_envvar, distro_images.image_tags)]])
    ~tag:Gcp_very_high_cpu
    [
      Printf.sprintf
        "scripts/ci/build-distro-images.sh %s"
        distro_images.dockerfile;
    ]

let job_debian_images =
  make_job_distro_images ~__POS__ ~version:"1.0" debian_images

let job_ubuntu_images =
  make_job_distro_images ~__POS__ ~version:"1.0" ubuntu_images

let job_fedora_images =
  make_job_distro_images ~__POS__ ~version:"1.0" fedora_images

let job_rockylinux_images =
  make_job_distro_images ~__POS__ ~version:"1.0" rockylinux_images

type compilation =
  | Amd64_only (* Built on amd64 runner *)
  | Arm64_only
    (* Built on arm64 runner. The image will be suffixed with -arm64 *)
  | Emulated
    (* Built on amd64 runners. Arm64 image is built using qumu.
       Use 1 runner / 1 job to create one multi-arch image *)
  | Native
(* Both amd64 and arm64 images are built on their respective native architectures
   Use 3 runners. 2 jobs for building the images, one job for merging the manifest
   must be added to create one multi-arch image. Both images are suffixed,
   repesctively, with -amd64 or -arm64 *)

(* Helper function to standardise the path of a base image built in the same
   pipeline. Used to build more complex base images and avoid code duplications *)
let base_dep_img image =
  Format.sprintf
    "${GCP_REGISTRY}/$CI_PROJECT_NAMESPACE/tezos/%s:${RELEASE}-${CI_COMMIT_REF_SLUG}"
    image

let jobs =
  (* This function can build docker images both in an emulated environment using
     qemu or natively. The advantage of choosing emulated vs native depends on
     the build time associated with the image. Small images are more efficiently
     built in an emulated environment, while larger images are better build
     natively.

     [name] is the name of the job.

     [matrix] is a parallel/matrix gitlab construct. Here we use it with the RELEASE
     variable to build multiple images for the same distribution, but different releases.

     [image_name] is the name of the final docker image.

     [base_name] is the name of the image upon the newly created image is FROM.

     [compilation] determines the type of the image.
     If [compilation] parameter is either set to [Emulated] or omitted then we
     build for two different architectures using qemu. This handles both build
     and merging the manifest of the images.

     If [compilation] is either [ Amd64_only ] or [ Arm64_only ] we build the
     images natively, but the arm64 image is going to be suffixed with "-arm64".

     If [compilation] is set to [Native] we build for both architectures using
     a native runner. In this case we also must add a merge manifest job.
     *)
  let make_job_base_images ~__POS__ ~name ~releases ~image_name ?base_name
      ~changes ?(compilation = Emulated) ?dependencies ~version dockerfile =
    (* cf. [scripts/ci/build-base-images.sh] for more details on the coupling between $PLATFORM and $TAGS *)
    let platform, tags =
      match compilation with
      | Amd64_only -> ("linux/amd64", [])
      | Arm64_only -> ("", [("TAGS", [Runner.Tag.show Gcp_arm64])])
      | Emulated -> ("linux/amd64,linux/arm64", []) (* default *)
      | Native ->
          ( "",
            [
              ( "TAGS",
                [Runner.Tag.show Gcp_very_high_cpu; Runner.Tag.show Gcp_arm64]
              );
            ] )
    in
    let emulated = tags = [] in
    let variables =
      [
        ("DISTRIBUTION", image_name);
        (* if the base name is passed explicitely, then we assume is a
           fully qualified image, otherwise we add the release component
           to the image name *)
        ( "IMAGE_PATH",
          if Option.is_none base_name then
            Format.asprintf "%s:$%s" image_name release_envvar
          else Option.get base_name );
        ("PLATFORM", platform);
        ("VERSION", Images.Base_images.(Format.asprintf "%a" version_pp version));
      ]
    in
    job_docker_authenticated
      ~__POS__
      ~name
      ~stage:Stages.images
      ~variables
      ~rules:
        [
          job_rule ~changes:(Changeset.encode changes) ~when_:On_success ();
          job_rule ~if_:Rules.force_rebuild ~when_:On_success ();
        ]
      ~parallel:(Matrix [[(release_envvar, releases)] @ tags])
      ~tag:(if emulated then Gcp_very_high_cpu else Dynamic)
      ?dependencies
      [Printf.sprintf "scripts/ci/build-base-images.sh %s" dockerfile]
  in
  let job_rust_based_images =
    make_job_base_images
      ~__POS__
      ~name:"oc.base-images.rust"
      ~image_name:"debian-rust"
      ~base_name:(base_dep_img "debian")
      ~releases:["trixie"]
      ~dependencies:(Dependent [Job job_debian_images])
      ~compilation:Native
      ~version:Images.Base_images.rust_toolchain_version
      ~changes:(Changeset.make ["images/base-images/Dockerfile.rust"])
      "images/base-images/Dockerfile.rust"
  in
  let job_rust_based_images_merge =
    job_docker_authenticated
      ~__POS__
      ~name:"oc.base-images.rust.merge"
      ~stage:Stages.images
      ~dependencies:(Dependent [Job job_rust_based_images])
      ~variables:
        [
          (release_envvar, "trixie");
          ( "VERSION",
            Images.Base_images.(
              Format.asprintf "%a" version_pp rust_toolchain_version) );
          ("IMAGE_NAME", "${GCP_REGISTRY}/tezos/tezos/debian-rust");
        ]
      ["scripts/ci/docker-merge-base-images.sh"]
  in
  let job_debian_homebrew_base_images =
    make_job_base_images
      ~__POS__
      ~name:"oc.base-images.debian-homebrew"
      ~image_name:"debian-homebrew"
      ~base_name:(base_dep_img "debian")
      ~dependencies:(Dependent [Job job_debian_images])
      ~releases:["trixie"]
      ~compilation:Amd64_only
      ~changes:
        (Changeset.make ["images/base-images/Dockerfile.debian-homebrew"])
      ~version:Images.Base_images.homebrew_version
      "images/base-images/Dockerfile.debian-homebrew"
  in
  [
    job_debian_images;
    job_ubuntu_images;
    job_fedora_images;
    job_rockylinux_images;
    job_rust_based_images;
    job_rust_based_images_merge;
    job_debian_homebrew_base_images;
  ]

let child_pipeline =
  Pipeline.register_child
    "base_images"
    ~description:"Build CI base images"
    ~jobs:(job_datadog_pipeline_trace :: jobs)
