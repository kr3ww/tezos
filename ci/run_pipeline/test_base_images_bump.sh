#!/bin/sh

# Trigger the minimum set of pipelines needed to test an MR that bumps the
# shared base-image tag (Base_images.base_images_tag in
# ci/lib_tezos_ci/tezos_ci.ml). See README.md in this directory for how this
# set was derived and what it does (and does not) cover.
#
# Run it from the MR branch, pushed to tezos/tezos. The GitLab API token is
# read from GITLAB_TOKEN, or prompted for once and passed to the individual
# trigger scripts.

set -eu

SCRIPT_DIR="$(cd "$(dirname "$0")" && echo "$(pwd -P)/")"
cd "$SCRIPT_DIR" || exit

if [ -z "${GITLAB_TOKEN:-}" ]; then
  # Ask for the API token once, without echoing it, instead of once per
  # triggered pipeline.
  stty -echo
  printf "Enter your GitLab API token: "
  read -r GITLAB_TOKEN
  stty echo
  printf "\n"
  export GITLAB_TOKEN
fi

# before_merging: build images, jsonnet, homebrew, rust, rust-sdk-bindings
# and alpine-docker-ci jobs.
./merge_request.sh

# debian/ubuntu install + keyring + systemd matrix, reproducibility, lintian.
TZ_SCHEDULE_KIND=debian.daily ./scheduled.sh

# python-install jobs on the ubuntu images.
TZ_SCHEDULE_KIND=documentation.daily ./scheduled.sh

# The only script-triggerable user of the ci-release image (release-page
# machinery, dry-run).
TZ_SCHEDULE_KIND=TEST_RELEASE ./scheduled.sh

# Container scans of the base images themselves.
TZ_SCHEDULE_KIND=SECURITY_SCANS ./scheduled.sh

# Docker snapshot/promote jobs.
TZ_SCHEDULE_KIND=schedule_docker_master_snapshot ./scheduled.sh

# oc.compile_sources_doc_* jobs; the only pipeline using the ubuntu-build
# image.
TZ_SCHEDULE_KIND=EXTENDED_TESTS ./scheduled.sh
