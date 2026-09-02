(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* This module defines the jobs related to security scans.
   - Vulnerability detection in Docker images. *)

open Gitlab_ci.Util
module Images = Tezos_ci.Images
module CI = Cacio.Shared

type docker_image = {
  image_ref : string; (* the full image reference like tezos/tezos:master *)
  job_name : string;
      (* the unique friendly job name associate to the scanning job *)
}

let build_images : docker_image list =
  List.map
    (fun tag ->
      {image_ref = "tezos/tezos:" ^ tag; job_name = "tezos-tezos-" ^ tag})
    ["latest"; "octez-evm-node-latest"; "master"]

(* Base and CI images. The scanned set is derived from
   [Images.Base_images.all], which records every image declared in that module,
   i.e. every image the base image pipelines build and push to the protected
   registry. Nothing is enumerated here, so a new base image -- or a new
   distribution release -- is scanned as soon as it is declared. *)
let base_image (entry : Images.Base_images.entry) =
  {
    image_ref = Format.asprintf "%a" Tezos_ci.Image.pp entry.image;
    (* [{name = "debian"; tag = "trixie-master-abcd1234"}] yields the job name
       [tezos-debian-trixie-master-abcd1234]. *)
    job_name = Format.asprintf "tezos-%s-%s" entry.name entry.tag;
  }

(* Base images deliberately left out of the scans, as (name, reason) pairs
   where the name is the one declared in [Images.Base_images] -- e.g.
   ["ubuntu-systemd"], which excludes every release of that image.

   Only use this for an image that cannot be scanned, not for one whose findings
   are inconvenient: an entry here removes the image from the vulnerability
   report entirely, and stays until someone deletes it. *)
let excluded_from_scans : (string * string) list = []

let base_images : docker_image list =
  let entries = Images.Base_images.all () in
  (* A name matching no image is a typo, and silently scanning it anyway would
     hide the mistake -- so fail while generating the pipeline instead. *)
  List.iter
    (fun (name, _reason) ->
      if
        not
          (List.exists
             (fun (entry : Images.Base_images.entry) -> entry.name = name)
             entries)
      then failwith ("excluded_from_scans: no base image named " ^ name))
    excluded_from_scans ;
  entries
  |> List.filter (fun (entry : Images.Base_images.entry) ->
         not (List.mem_assoc entry.name excluded_from_scans))
  |> List.map base_image

(* Scans the [image] image. A scanning report artifact is produced.
   The source image is pulled, pushed to GCP Artifact Registry at
   [us-central1-docker.pkg.dev/nl-gitlab-runner/image-scanning], and
   scanned via the GCP AR On-Demand Scanning API.

   This is a parameterized job family: each unique [image] argument yields a
   distinct CI job. [Cacio.parameterize] ensures that calling this function
   multiple times with the same argument returns the same Cacio job object,
   which is required for correct [~needs] references (e.g. from
   [job_container_scanning_slack_notification] and from
   [job_container_scanning_merge_reports]). *)
let job_container_scanning =
  Cacio.parameterize @@ fun image ->
  let full_image_name = image.image_ref in
  let report = "gl-container-scanning-report-" ^ image.job_name ^ ".json" in
  CI.job
    ("container_scanning_" ^ image.job_name)
    ~__POS__
    ~description:("Container scanning of [" ^ full_image_name ^ "]")
    ~stage:Test
    ~image:Images.Base_images.alpine_docker_ci
    ~services:[{name = Images.Base_images.dind_service}]
    ~retry:Tezos_ci.dind_retry
    ~artifacts:(artifacts [report])
    ~variables:[("FULL_IMAGE_NAME", full_image_name); ("REPORT", report)]
    ~script:
      [
        (* Wait for the Docker-in-Docker daemon to be ready before the
           script issues [docker pull]. *)
        ". ./scripts/ci/docker_wait_for_daemon.sh";
        ". ./scripts/ci/container_scanning_generate_reports_with_gcp.sh";
      ]

(* For each image listed in [build_images], emits a dedicated Slack notification
   job that reports the per-image scan result.
   By calling [job_container_scanning image] internally, this function
   automatically depends on the correct scanning job for the given image. *)
let job_container_scanning_slack_notification =
  Cacio.parameterize @@ fun image ->
  let full_image_name = image.image_ref in
  let report = "gl-container-scanning-report-" ^ image.job_name ^ ".json" in
  CI.job
    ("container_scanning_slack_notification_" ^ image.job_name)
    ~__POS__
    ~description:
      ("Report on Slack the results of the scan for [" ^ full_image_name ^ "]")
    ~stage:Test
    ~image:Images.Base_images.alpine_monitoring
    ~needs:[(Artifacts, job_container_scanning image)]
    ~variables:[("REPORT", report)]
    ~script:
      [
        ". ./scripts/ci/container_scanning_slack_notification.sh "
        ^ full_image_name;
      ]

(* Merges reports from individual image scans into a single report
   compatible with Gitlab's vulnerability report.
   https://gitlab.com/tezos/tezos/-/security/vulnerability_report *)
let all_scanning_jobs =
  List.map job_container_scanning (build_images @ base_images)

let job_container_scanning_merge_reports =
  let jq_slurp_filter =
    "'{ version: .[0].version, scan: .[0].scan, vulnerabilities: \
     map((.vulnerabilities // [])[]), remediations: map((.remediations // \
     [])[])}'"
  in
  CI.job
    "container_scanning_merge_reports"
    ~__POS__
    ~description:
      "Merge container scanning reports in a single one fitted for Gitlab \
       Vulnerability report"
    ~stage:Test
    ~image:Images.Base_images.alpine_monitoring
    ~needs:(List.map (fun j -> (Cacio.Artifacts, j)) all_scanning_jobs)
    ~artifacts:
      (artifacts
         ~reports:
           (reports ~container_scanning:"gl-container-scanning-report.json" ())
         ["gl-container-scanning-report.json"])
    ~script:
      [
        (* Merge of all container scanning reports: the vulnerability
           arrays are merged into a single one. *)
        "jq --slurp " ^ jq_slurp_filter
        ^ " gl-container-scanning-report-* > gl-container-scanning-report.json";
      ]

let slack_jobs = List.map job_container_scanning_slack_notification build_images

(* We only explicitly register the reporting jobs.
   Cacio pulls in the scan jobs automatically via the transitive closure
   of the dependency graph. This reflects the intent: the scans are an
   implementation detail of producing the reports. *)
let register () =
  Cacio.register_jobs
    Schedule_security_scans
    (List.map
       (fun j -> (Cacio.Auto, j))
       (job_container_scanning_merge_reports :: slack_jobs))
