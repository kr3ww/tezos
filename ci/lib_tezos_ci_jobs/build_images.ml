(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Gitlab_ci.Types
open Gitlab_ci.Util
open Tezos_ci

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

let jobs =
  let make_job_base_images ~__POS__ ~name ~matrix ~image_name ?base_name
      ?(changes = Changeset.make []) ?(compilation = Emulated) ~version
      dockerfile =
    let script =
      Printf.sprintf "scripts/ci/build-base-images.sh %s" dockerfile
    in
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
        ( "IMAGE_PATH",
          if Option.is_none base_name then image_name else Option.get base_name
        );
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
      ~parallel:(Matrix [matrix @ tags])
      ~tag:(if emulated then Gcp_very_high_cpu else Dynamic)
      [script]
  in
  let client_libs_images =
    let changes =
      Changeset.make ["images/client-libs-dependencies/Dockerfile"]
    in
    make_job_base_images
      ~__POS__
      ~name:"oc.build-images.client_libs"
      ~image_name:"client_libs"
      ~matrix:[("RELEASE", ["trixie"])]
      ~version:Images.Base_images.debian_version
      ~changes
      "images/client-libs-dependencies/Dockerfile"
  in
  [client_libs_images]

let child_pipeline =
  Pipeline.register_child
    "build_images"
    ~description:"Build CI build images"
    ~jobs:(job_datadog_pipeline_trace :: jobs)
