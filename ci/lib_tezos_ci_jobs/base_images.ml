(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Gitlab_ci.Types
open Gitlab_ci.Util
open Tezos_ci

let debian_releases = ["unstable"; "bookworm"; "trixie"]

let debian_matrix = [("RELEASE", debian_releases)]

let ubuntu_releases = ["noble"; "jammy"; "plucky"; "22.04"; "24.04"; "25.10"]

let ubuntu_matrix = [("RELEASE", ubuntu_releases)]

let rockylinux_releases = ["9"; "10"]

let rockylinux_matrix = [("RELEASE", rockylinux_releases)]

let fedora_releases = ["39"; "41"; "42"]

let fedora_matrix = [("RELEASE", fedora_releases)]

(* Helper function to standardise the path of a base image built in the same
   pipeline. Used to build more complex base images and avoid code duplications *)
let base_dep_img_name image =
  let prefix = "${GCP_REGISTRY}/$CI_PROJECT_NAMESPACE/tezos" in
  let tag = "${RELEASE}-${CI_COMMIT_REF_SLUG}" in
  Format.sprintf "%s/%s:%s" prefix image tag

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

type base_images_job = {
  job : tezos_job;
  image_name : string;
  changeset : Changeset.t;
}
(* Datatype to organise all the components associated to a build image.
   - the [job] that is used to create the image
   - the [image_name] that is used to identify the image in the registry
     and as dependency
   - the [changeset] associated to this job and it is used to complement
     the changeset of dependant images
*)

type upstream_image = Pipeline_dep of base_images_job | Upstream of string
(* Datatype to differenciate between variable passed with IMAGE_PATH to the
   dockerfile via --build-arg IMAGE=IMAGE_PATH.
   Upstream is the name of an upstream image ( eg. debian:trixie )
   Pipeline_dep is the name of an image generate in this pipeline ( eg.
   ${GCP_REGISTRY}/$CI_PROJECT_NAMESPACE/tezos/debian:trixie-$COMMIT_REF_SLUG )
*)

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
     It can be either the upstream image, or an image generated in this pipeline.

     [compilation] determines the type of the image.
     If [compilation] parameter is either set to [Emulated] or omitted then we
     build for two different architectures using qemu. This handles both build
     and merging the manifest of the images.

     If [compilation] is either [ Amd64_only ] or [ Arm64_only ] we build the
     images natively, but the arm64 image is going to be suffixed with "-arm64".

     If [compilation] is set to [Native] we build for both architectures using
     a native runner. In this case we also must add a merge manifest job.
     *)
  let make_job_base_images ~__POS__ ~name ~matrix ~image_name
      ?(base_name = Upstream image_name) ?(compilation = Emulated) ?dependencies
      dockerfile =
    let script =
      Printf.sprintf "scripts/ci/build-base-images.sh %s" dockerfile
    in
    (* cf. [scripts/ci/build-base-images.sh] for more details on
       the coupling between $PLATFORM and $TAGS *)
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
          match base_name with
          | Upstream name -> Format.asprintf "%s:$RELEASE" name
          | Pipeline_dep job -> base_dep_img_name job.image_name );
        ("PLATFORM", platform);
      ]
    in
    let changes =
      (* we assemble the changeset for each job automatically.
         we consider the dockerfile, all files used in the dockerfile
         with a ADD/COPY statement, the build script used to generate
         this image, and optionally the changeset associated to the
         image the we depend upon *)
      let build_scripts = ["scripts/ci/build-base-images.sh"] in
      let merge_scripts =
        if compilation = Native then ["scripts/ci/docker-merge-base-images.sh"]
        else []
      in
      let base_changeset =
        match base_name with
        | Pipeline_dep {changeset; _} -> changeset
        | _ -> Changeset.make []
      in
      Changeset.union
        base_changeset
        (Changeset.make
           (dockerfile
           :: (build_scripts @ merge_scripts
              @ Tezos_ci.docker_files_dependencies dockerfile)))
    in
    {
      job =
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
          ~parallel:(Matrix [matrix @ tags])
          ~tag:(if emulated then Gcp_very_high_cpu else Dynamic)
          ?dependencies
          [script];
      changeset = changes;
      image_name;
    }
  in
  let job_debian_based_images =
    make_job_base_images
      ~__POS__
      ~name:"oc.base-images.debian"
      ~image_name:"debian"
      ~matrix:debian_matrix
      "images/base-images/Dockerfile.debian"
  in
  let job_ubuntu_based_images =
    make_job_base_images
      ~__POS__
      ~name:"oc.base-images.ubuntu"
      ~image_name:"ubuntu"
      ~matrix:ubuntu_matrix
      "images/base-images/Dockerfile.debian"
  in
  let job_fedora_based_images =
    make_job_base_images
      ~__POS__
      ~name:"oc.base-images.fedora"
      ~image_name:"fedora"
      ~matrix:fedora_matrix
      "images/base-images/Dockerfile.rpm"
  in
  let job_rockylinux_based_images =
    make_job_base_images
      ~__POS__
      ~name:"oc.base-images.rockylinux"
      ~image_name:"rockylinux"
      ~base_name:(Upstream "rockylinux/rockylinux")
      ~matrix:rockylinux_matrix
      "images/base-images/Dockerfile.rpm"
  in
  let job_rust_based_images, job_rust_based_images_merge =
    let dockerfile = "images/base-images/Dockerfile.rust" in
    let rust_image =
      make_job_base_images
        ~__POS__
        ~name:"oc.base-images.rust"
        ~image_name:"debian-rust"
        ~base_name:(Pipeline_dep job_debian_based_images)
        ~matrix:[("RELEASE", ["trixie"])]
        ~dependencies:(Dependent [Job job_debian_based_images.job])
        ~compilation:Native
        dockerfile
    in
    let changeset =
      Changeset.union
        rust_image.changeset
        (Changeset.make
           ([
              dockerfile;
              "scripts/ci/docker-merge-base-images.sh";
              (* this must to be here as well because it's in the
              changeset of the 'images' job *)
              "scripts/ci/build-base-images.sh";
            ]
           @ Tezos_ci.docker_files_dependencies dockerfile))
    in
    let merge =
      {
        changeset;
        image_name = "debian-rust";
        job =
          job_docker_authenticated
            ~__POS__
            ~name:"oc.base-images.rust.merge"
            ~stage:Stages.images
            ~dependencies:(Dependent [Job rust_image.job])
            ~rules:
              [
                job_rule
                  ~changes:(Changeset.encode changeset)
                  ~when_:On_success
                  ();
                job_rule ~if_:Rules.force_rebuild ~when_:On_success ();
              ]
            ~variables:
              [
                ("RELEASE", "trixie");
                ("IMAGE_NAME", "${GCP_REGISTRY}/tezos/tezos/debian-rust");
              ]
            ["scripts/ci/docker-merge-base-images.sh"];
      }
    in
    (rust_image, merge)
  in
  let job_debian_homebrew_base_images =
    make_job_base_images
      ~__POS__
      ~name:"oc.base-images.debian-homebrew"
      ~image_name:"debian-homebrew"
      ~base_name:(Pipeline_dep job_debian_based_images)
      ~dependencies:(Dependent [Job job_debian_based_images.job])
      ~matrix:[("RELEASE", ["trixie"])]
      ~compilation:Amd64_only
      "images/base-images/Dockerfile.debian-homebrew"
  in
  List.map
    (fun j -> j.job)
    [
      job_debian_based_images;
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
