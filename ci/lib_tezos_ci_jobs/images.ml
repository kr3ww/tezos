(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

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

  (* temp - to test *)
  let flavor_releases_test = function
    | Debian -> ["stable"]
    | Ubuntu -> ["25.10"]
    | Fedora -> ["43"]
    | Rockylinux -> ["8"]

  let distros_test =
    let flavor_distros flavor =
      List.map (distro flavor) (flavor_releases_test flavor)
    in
    List.concat_map flavor_distros [Debian]
  (*; Ubuntu; Fedora; Rockylinux]*)
end

(* TODO mv it to [tezos_ci] *)
module Images_new = struct
  type platform = Multi | Amd64 | Arm64

  let string_of_platform = function
    | Multi -> "linux/amd64,linux/arm64"
    | Amd64 -> "linux/amd64"
    | Arm64 -> "linux/arm64"

  type registry = Docker_hub | Gcp
  (* | Gcp_protected (* maybe all images in protected registry? *) *)

  (* Distinction made to avoid having longer names in our own
     registry.
     IMO would be simpler to consider that for upstream
     image, we use internally the same image name as the Docker
     Hub's. *)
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

  let get_image_name_tag = function
    | Upstream image -> (image.image_name, image.image_tag)
    | Internal image -> (image.image_name, image.image_tag)

  (* NB: not used presently *)
  let get_platform = function
    | Upstream _ ->
        Multi (* Always multi-platform images in Docker Hub AFAICT *)
    | Internal image -> image.platform

  type dependent_image = {
    produced_image : internal_image;
    base_image : image;
    dockerfile : string;
  }

  let has_internal_dep ({base_image; _} : dependent_image) =
    match base_image with Upstream _ -> false | Internal _ -> true

  let has_upstream_dep = function img -> not (has_internal_dep img)

  (* let image_tag_of_dependent_image dependent_image = *)
  (*   dependent_image.produced_image.image_tag *)

  let name_of_dependent_image dependent_image =
    (dependent_image.produced_image.image_name |> string_of_image_name)
    ^ "-" ^ dependent_image.produced_image.image_tag

  let name_with_tag image_name image_tag =
    string_of_image_name image_name ^ ":" ^ image_tag

  let produced_image_name_tag dependent_image =
    name_with_tag
      dependent_image.produced_image.image_name
      dependent_image.produced_image.image_tag

  let base_image_name_tag dependent_image =
    let image_name, image_tag = get_image_name_tag dependent_image.base_image in
    name_with_tag image_name image_tag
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

let debian_homebrew : dependent_image =
  {
    produced_image = internal_image (Image "debian-homebrew") "trixie" Amd64;
    base_image = Internal (internal_image (Image "debian") "trixie" Multi);
    dockerfile = "images/base-images/Dockerfile.debian-homebrew";
  }

(* Table that maps a dependent image to the job building it. Needed to
   compute job dependencies. *)
let image_jobs_tbl = Hashtbl.create 50

let job_dependent_image ~__POS__ dependent_image =
  let platform = dependent_image.produced_image.platform in
  (* We are using an Amd64 runner in this job, thus cannot produce
     Arm64 specific images. *)
  (* TODO debian-rust: define runner tag from platform *)
  (match platform with
  | Multi | Amd64 -> ()
  | Arm64 -> failwith "Building Arm64 image on Amd64 runner") ;
  Tezos_ci.job_docker_authenticated
    ~__POS__
    ~name:("images." ^ name_of_dependent_image dependent_image)
    ~stage:Tezos_ci.Stages.images
    ~variables:
      [
        ("PRODUCED_IMAGE", produced_image_name_tag dependent_image);
        ("BASE_IMAGE", base_image_name_tag dependent_image);
        (* TODO check that PLATFORM is compatible with runner used in job *)
        ("PLATFORM", string_of_platform platform);
      ]
    ~rules:
      [
        (let changes =
           Tezos_ci.Changeset.make
             [dependent_image.dockerfile; "scripts/ci/build-images.sh"]
           |> Tezos_ci.Changeset.encode
         in
         Gitlab_ci.Util.job_rule ~changes ~when_:On_success ());
      ]
    ~tag:Gcp_very_high_cpu
    [Printf.sprintf "scripts/ci/build-images.sh %s" dependent_image.dockerfile]

let distros_jobs_tbl =
  List.iter
    (fun dependent_image ->
      Hashtbl.add
        image_jobs_tbl
        dependent_image
        (job_dependent_image ~__POS__ dependent_image))
    (List.map distro_dependent_image Distros.distros_test)

let distros_jobs =
  (Hashtbl.to_seq_values image_jobs_tbl |> List.of_seq)
  @ [job_dependent_image ~__POS__ debian_homebrew]

(* TODO list
       - add debian-homebrew
       - add debian-rust
       - polish changesets and needs
       - explore if using matrix:parallel is possible w/o further extension in CIAO
       - test on protected branches and see if we can avoid using [protected_gcp] tag cf. [build-images.sh]

     *)

(* rewriting of Images_new above *)
module Images2 = struct
  type platform = Multi | Amd64 | Arm64

  let string_of_platform = function
    | Multi -> "linux/amd64,linux/arm64"
    | Amd64 -> "linux/amd64"
    | Arm64 -> "linux/arm64"

  type registry = Docker_hub | Gcp
  (* | Gcp_protected (* maybe all images in protected registry? *) *)

  (* Distinction made to avoid having longer names in our own
     registry.
     IMO would be simpler to consider that for upstream
     image, we use internally the same image name as the Docker
     Hub's. *)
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

  (* NEW!! *)
  (* NB recursive type to recursively get image's dependencies. *)
  (* replace Images_new.dependent_image *)
  type image =
    | Upstream of upstream_image
    | Internal of {
        image : generic_image;
        base_image : image;
        dockerfile : string;
      }

  let rec internal_deps image =
    match image with
    | Upstream _ -> []
    | Internal {base_image; _} ->
        base_image
        :: internal_deps
             base_image (* not tail-recursive but height should be < 10 *)

  let job_internal_image ~__POS__ image =
    match image with
    | Upstream _ ->
        failwith
          "[job_internal_image] is applied to an upstream image. Should be \
           applied only to internal image."
    | Internal {image; base_image; dockerfile} ->
        ignore base_image ;
        (* TODO *)
        Tezos_ci.job_docker_authenticated
          ~__POS__
          ~name:("images." ^ "TODO" (*name_of_dependent_image generic_image*))
          ~stage:Tezos_ci.Stages.images
          ~variables:
            [
              ("PRODUCED_IMAGE", "TODO" (*generic_image.image_name*));
              ("BASE_IMAGE", "TODO" (*image_name_tag base_image*));
              (* TODO check that PLATFORM is compatible with runner used in job *)
              ("PLATFORM", string_of_platform image.platform);
            ]
          ~rules:
            [
              (let changes =
                 Tezos_ci.Changeset.make
                   [dockerfile; "scripts/ci/build-images.sh"]
                 |> Tezos_ci.Changeset.encode
               in
               Gitlab_ci.Util.job_rule ~changes ~when_:On_success ());
            ]
            (* NB may not be supported with [matrix] *)
          ~tag:
            (match image.platform with
            | Amd64 | Multi -> Gcp_very_high_cpu
            | Arm64 -> Gcp_arm64)
          [Printf.sprintf "scripts/ci/build-images.sh %s" dockerfile]
end
