(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* This module defines the jobs of the pipelines scanning Docker
   images for vulnerability detection.

   These pipelines run daily on the [master] branch. *)

open Gitlab_ci.Util
open Tezos_ci

(* Scans a Docker image to detect CVEs. Based on a template provided by Gitlab. *)
let job_container_scanning ?(dockerfile_path = "build.Dockerfile") docker_image
    : tezos_job =
  job
    ~__POS__
    ~name:"container_scanning"
    ~stage:Stages.scan
    ~template:Jobs_container_scanning
    ~variables:
      [
        ("CS_IMAGE", docker_image);
        ("SECURE_LOG_LEVEL", "info");
        ("CS_DOCKERFILE_PATH", dockerfile_path);
      ]
    ~description:(Format.sprintf "Scanning image %s" docker_image)
    ~artifacts:
      (artifacts
         [
           "gl-container-scanning-report.json";
           "gl-dependency-scanning-report.json";
           "\"**/gl-sbom-*.cdx.json\"";
         ])
    ~git_strategy:Fetch
    ["gtcs scan"]

let job_container_scanning_slack_notification ?dockerfile_path docker_image :
    tezos_job =
  job
    ~__POS__
    ~name:"container_scanning_slack_notification"
    ~description:"Report on Slack the results of the scan"
    ~dependencies:
      (Dependent
         [Artifacts (job_container_scanning ?dockerfile_path docker_image)])
    ~stage:Stages.scan
    ~image:Images.CI.monitoring
    [". ./scripts/ci/container_scanning_slack_notification.sh " ^ docker_image]

let jobs ?dockerfile_path docker_image : tezos_job list =
  [
    Common.job_datadog_pipeline_trace;
    job_container_scanning ?dockerfile_path docker_image;
    job_container_scanning_slack_notification ?dockerfile_path docker_image;
  ]

let job_container_scanning_image ?(docker_image = "tezos/tezos") docker_tag :
    tezos_job =
  let full_image_name = docker_image ^ ":" ^ docker_tag in
  let report = "gl-container-scanning-" ^ docker_tag ^ "-report.json" in
  job
    ~__POS__
    ~name:("container_scanning_" ^ docker_tag)
    ~description:("Container scanning of [" ^ full_image_name ^ "]")
    ~stage:Stages.test
    ~image:Images.trivy
    ~dependencies:(Dependent [])
    ~artifacts:(artifacts [report])
    ~cache:[cache ~key:"trivy" [".trivycache/"]]
    ~variables:
      [
        ("TRIVY_NO_PROGRESS", "true");
        ("TRIVY_CACHE_DIR", ".trivycache/");
        ("FULL_IMAGE_NAME", full_image_name);
        ("REPORT", report);
      ]
    [". ./scripts/ci/container_scanning_generate_reports.sh"]

let tags = ["latest"; "octez-evm-node-v0.25"]

let job_container_scanning_image_list =
  List.map job_container_scanning_image tags

(* TODO generalise it: add a list of images as an argument *)
let job_container_scanning_merge_reports : tezos_job =
  job
    ~__POS__
    ~name:"container_scanning_merge_reports"
    ~description:
      "Merge container scanning reports in a single one fitted for Gitlab \
       Vulnerability report"
    ~dependencies:
      (Dependent
         [
           Artifacts (job_container_scanning_image "latest");
           Artifacts (job_container_scanning_image "octez-evm-node-v0.25");
         ])
    ~stage:Stages.test
    ~image:Images.CI.monitoring
    ~artifacts:
      (artifacts
         ~reports:
           (reports ~container_scanning:"gl-container-scanning-report.json" ())
         [])
    [". ./scripts/ci/container_scanning_merge_reports.sh"]

let jobs_security_scans : tezos_job list =
  Common.job_datadog_pipeline_trace :: job_container_scanning_merge_reports
  :: job_container_scanning_image_list

(* [ *)
(*   Common.job_datadog_pipeline_trace; *)
(*   job_container_scanning_image "latest"; *)
(*   job_container_scanning_image "octez-evm-node-v0.25"; *)
(*   job_container_scanning_merge_reports; *)
(* ] *)
