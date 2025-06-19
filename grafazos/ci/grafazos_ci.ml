(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

module CAPI = Capiche.Make (struct
  let name = "grafazos"

  let paths = ["grafazos/**/*"]
end)

let job_build =
  Capiche.parameterize @@ fun stage ->
  CAPI.job
    "build"
    ~__POS__
    ~image:Tezos_ci.Images.jsonnet
    ~stage
    ~description:"Build the Grafazos dashboards."
    ~artifacts:
      (Gitlab_ci.Util.artifacts
         ~name:"grafazos-dashboards"
         ~expire_in:(Duration (Days 1))
         ~when_:On_success
         ["grafazos/output/**/*.json"])
    [
      "cd grafazos/";
      (* For security, we explicitly install v11.1.0
         which corresponds to commit [1ce5aec]. *)
      "jb install github.com/grafana/grafonnet/gen/grafonnet-v11.1.0@1ce5aec";
      "make";
    ]

let job_gitlab_release =
  Capiche.parameterize @@ fun _release_pipeline_type ->
  CAPI.job
    "gitlab_release"
    ~__POS__
    ~image:Tezos_ci.Images.ci_release
    ~stage:Publish
    ~description:"Create a GitLab release for Grafazos."
    ~needs:[(Artifacts, job_build Build)]
    ["./grafazos/scripts/releases/create_gitlab_release.sh"]

let job_release_page =
  Capiche.parameterize @@ fun (pipeline_type : Capiche.release_pipeline_type) ->
  CAPI.job
    "release_page"
    ~__POS__
    ~image:Tezos_ci.Images.ci_release
    ~stage:Publish
    ~description:
      "Update the Grafazos release page. If running in a test pipeline, the \
       assets are pushed in the [release-page-test.nomadic-labs.com] bucket. \
       Otherwise they are pushed in [site.prod.octez.tezos.com]. Then its \
       [index.html] is updated accordingly."
    ~needs:[(Artifacts, job_build Build)]
    ~artifacts:
      (Gitlab_ci.Util.artifacts
         ~expire_in:(Duration (Days 1))
         ["./index.md"; "index.html"])
    ~variables:
      (match pipeline_type with
      | Test ->
          [
            ("S3_BUCKET", "release-page-test.nomadic-labs.com");
            ("DISTRIBUTION_ID", "E19JF46UG3Z747");
            ("AWS_ACCESS_KEY_ID", "${AWS_KEY_RELEASE_PUBLISH}");
            ("AWS_SECRET_ACCESS_KEY", "${AWS_SECRET_RELEASE_PUBLISH}");
          ]
      | Real ->
          [
            ("S3_BUCKET", "site-prod.octez.tezos.com/releases");
            ("URL", "octez.tezos.com");
            ("DISTRIBUTION_ID", "${CLOUDFRONT_DISTRIBUTION_ID}");
          ])
    ["./grafazos/scripts/releases/publish_release_page.sh"]

let register () =
  CAPI.register_before_merging_jobs [(Auto, job_build Test)] ;
  CAPI.register_master_jobs [] ;
  CAPI.register_scheduled_pipeline
    "daily"
    ~description:"Daily tests to run for Grafazos."
    [(Auto, job_build Test)] ;
  CAPI.register_release_jobs
    [(Auto, job_gitlab_release); (Manual, job_release_page)] ;
  (* TODO: octez_monitoring.yml ran [job_build] too.
     This pipeline is only used so that Corentin's sentinel scripts
     can download the artifacts, but in the future those scripts
     should instead download from the release page,
     so we will delete the monitoring child pipeline. *)
  ()
