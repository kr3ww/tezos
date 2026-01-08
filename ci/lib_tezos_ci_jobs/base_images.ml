(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Gitlab_ci.Types
open Gitlab_ci.Util
open Tezos_ci

type docker_image = {
  registry : string option; (* if [None], Docker Hub *)
  image_name : string;
  image_tag : string option; (* if [None], "latest" *)
  dockerfile : string;
}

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

let debian_releases = ["unstable"; "bookworm"; "trixie"]

let ubuntu_releases = ["noble"; "jammy"; "plucky"]

let rockylinux_releases = ["9.3"; "9.6"; "10.0"]

let fedora_releases = ["39"; "41"; "42"]

(* take 1: single distro *)

type 'a linux_distro = {flavor : 'a flavor; release : string}

(* let make_distros flavor releases = *)
(*   List.map (fun release -> {flavor; release}) releases *)

(* let make_all_distros lst = *)
(*   List.concat_map (fun (flavor, releases) -> make_distros flavor releases) lst *)

(* let debian_distros = *)
(*   make_all_distros [(Debian, debian_releases); (Ubuntu, ubuntu_releases)] *)

(* let toto = docker_image_of_linux_distro (List.hd debian_distros) *)

(* let rpm_distros = *)
(*   make_all_distros *)
(*     [(Fedora, fedora_releases); (Rockylinux, rockylinux_releases)] *)

let docker_image_of_linux_distro (type a) (distro : a linux_distro) =
  {
    registry = None;
    (* Docker Hub *)
    image_name =
      (match distro.flavor with
      | Debian -> "debian"
      | Ubuntu -> "ubuntu"
      | Fedora -> "fedora"
      | Rockylinux -> "rockylinux/rockylinux");
    image_tag = Some distro.release;
    dockerfile =
      (match distro.flavor with
      | Debian | Ubuntu -> "images/base-images/Dockerfile.debian"
      | Fedora | Rockylinux -> "images/base-images/Dockerfile.rpm");
  }

(* take 2 : group of flavor distros *)

type 'a flavor_distros = {flavor : 'a flavor; releases : string list}

let flavor_distros flavor releases = {flavor; releases}

let make_all_flavor_distros lst =
  List.map (fun (flavor, releases) -> {flavor; releases}) lst

type all_distros = {
  debian_distros : debian_family flavor_distros;
  fedora_distros : rpm_family flavor_distros;
}

(* let distros = *)
(*   { *)
(*     debian_distros = flavor_distros Debian debian_releases; *)
(*     fedora_distros = flavor_distros Fedora fedora_releases; *)
(*   } *)

let debian_distros = flavor_distros Debian debian_releases

let fedora_distros = flavor_distros Fedora fedora_releases

type flavor_images = {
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

let fedora_images = flavor_images_of_flavor_distros fedora_distros

(* type all_distro_images = { *)
(*     debian_images : flavor_images ; *)
(*     fedora_images : flavor_images ; *)
(*   } *)

let release_envvar = "RELEASE"

let make_job_distro_images ~__POS__ ~version distro_images =
  let platform = "linux/amd64,linux/arm64" in
  let variables =
    [
      ("DISTRIBUTION", distro_images.image_name);
      (* if the base name is passed explicitely, then we assume is a
           fully qualified image, otherwise we add the release component
           to the image name *)
      ( "IMAGE_PATH",
        Format.asprintf "%s:$%s" distro_images.image_name release_envvar );
      ("PLATFORM", platform);
      ("VERSION", version);
    ]
  in
  let changeset = Changeset.make [distro_images.dockerfile] in
  job_docker_authenticated
    ~__POS__
    ~name:(Format.asprintf "oc.base-images.%s" distro_images.image_name)
    ~stage:Stages.images
    ~variables
    ~rules:
      [
        job_rule ~changes:(Changeset.encode changeset) ~when_:On_success ();
        job_rule ~if_:Rules.force_rebuild ~when_:On_success ();
      ]
    ~parallel:(Matrix [[(release_envvar, distro_images.image_tags)]])
    ~tag:Gcp_very_high_cpu
    [
      Printf.sprintf
        "scripts/ci/build-base-images.sh %s"
        distro_images.dockerfile;
    ]

let job_debian_images =
  make_job_distro_images ~__POS__ ~version:"1.0" debian_images

let job_fedora_images =
  make_job_distro_images ~__POS__ ~version:"1.0" fedora_images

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

type base_image = {
  name : string;
  upstream_image : docker_image;
  compilation_mode : compilation;
  dockerfile : string;
}

(*
let make_job_base_images ~__POS__
    ?(compilation = Emulated) ?dependencies docker_image =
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
              [Runner.Tag.show Gcp_very_high_cpu; Runner.Tag.show Gcp_arm64] );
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

  *)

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
  let job_debian_based_images =
    make_job_base_images
      ~__POS__
      ~name:"oc.base-images.debian"
      ~image_name:"debian"
      ~releases:debian_releases
      ~changes:(Changeset.make ["images/base-images/Dockerfile.debian"])
      ~version:Images.Base_images.debian_version
      "images/base-images/Dockerfile.debian"
  in
  let job_ubuntu_based_images =
    make_job_base_images
      ~__POS__
      ~name:"oc.base-images.ubuntu"
      ~image_name:"ubuntu"
      ~releases:ubuntu_releases
      ~changes:(Changeset.make ["images/base-images/Dockerfile.debian"])
      ~version:Images.Base_images.debian_version
      "images/base-images/Dockerfile.debian"
  in
  let job_fedora_based_images =
    make_job_base_images
      ~__POS__
      ~name:"oc.base-images.fedora"
      ~image_name:"fedora"
      ~releases:fedora_releases
      ~changes:(Changeset.make ["images/base-images/Dockerfile.rpm"])
      ~version:Images.Base_images.rpm_version
      "images/base-images/Dockerfile.rpm"
  in
  let job_rockylinux_based_images =
    make_job_base_images
      ~__POS__
      ~name:"oc.base-images.rockylinux"
      ~image_name:"rockylinux"
      ~base_name:"rockylinux/rockylinux:$RELEASE"
      ~releases:rockylinux_releases
      ~changes:(Changeset.make ["images/base-images/Dockerfile.rpm"])
      ~version:Images.Base_images.rpm_version
      "images/base-images/Dockerfile.rpm"
  in
  let job_rust_based_images, job_rust_based_images_merge =
    let images =
      make_job_base_images
        ~__POS__
        ~name:"oc.base-images.rust"
        ~image_name:"debian-rust"
        ~base_name:(base_dep_img "debian")
        ~releases:["trixie"]
        ~dependencies:(Dependent [Job job_debian_based_images])
        ~compilation:Native
        ~version:Images.Base_images.rust_toolchain_version
        ~changes:(Changeset.make ["images/base-images/Dockerfile.rust"])
        "images/base-images/Dockerfile.rust"
    in
    let merge =
      job_docker_authenticated
        ~__POS__
        ~name:"oc.base-images.rust.merge"
        ~stage:Stages.images
        ~dependencies:(Dependent [Job images])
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
    (images, merge)
  in
  let job_debian_homebrew_base_images =
    make_job_base_images
      ~__POS__
      ~name:"oc.base-images.debian-homebrew"
      ~image_name:"debian-homebrew"
      ~base_name:(base_dep_img "debian")
      ~dependencies:(Dependent [Job job_debian_based_images])
      ~releases:["trixie"]
      ~compilation:Amd64_only
      ~changes:
        (Changeset.make ["images/base-images/Dockerfile.debian-homebrew"])
      ~version:Images.Base_images.homebrew_version
      "images/base-images/Dockerfile.debian-homebrew"
  in
  [
    job_debian_images;
    job_ubuntu_based_images;
    job_fedora_based_images;
    job_rockylinux_based_images;
    job_rust_based_images;
    job_rust_based_images_merge;
    job_debian_homebrew_base_images;
  ]

let child_pipeline =
  Pipeline.register_child
    "base_images"
    ~description:"Build CI base images"
    ~jobs:(job_datadog_pipeline_trace :: jobs)
