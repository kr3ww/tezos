(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* hadolint *)
let job_hadolint =
  Tezos_ci.job
    ~__POS__
    ~allow_failure:Yes
    ~name:"hadolint"
    ~image:Common.Images.hadolint
    ~stage:Common.Stages.lint
    ["hadolint ./images_base/ci-docker/Dockerfile"]

let job_docker_buildx =
  Tezos_ci.job
    ~__POS__
    ~name:"docker-buildx"
    ~stage:Common.Stages.images
    ~image:Common.Images.docker
    ~services:[{name = "docker:${DOCKER_VERSION}-dind"}]
      (* cf. [docker_version] also used in [Common.job_docker_authenticated] *)
      (* TODO update it *)
    ~variables:[("DOCKER_VERSION", Common.docker_version)]
    ~before_script:
      [
        "./scripts/ci/docker_wait_for_daemon.sh";
        "./scripts/ci/docker_check_version.sh ${DOCKER_VERSION}";
      ]
    ["./images_base/ci-docker/scripts/build.sh"]

let jobs () =
  [Common.job_datadog_pipeline_trace; job_docker_buildx; job_hadolint]
