#!/bin/sh
set -eu

### Promote a specified image to a target tag (default: latest).
### Wrapper around docker_promote.sh for Octez release pipelines.
###
### Usage: docker_promote_to_latest.sh [TARGET_TAG [RELEASE_SCRIPT]]

current_dir=$(cd "$(dirname "${0}")" && pwd)

ci_commit_tag=$(git tag --points-at HEAD)
export CI_COMMIT_TAG="${ci_commit_tag}"

target_tag="${1:-latest}"
release_script="${2:-./scripts/releases/octez-release.sh}"

# shellcheck source=./scripts/releases/octez-release.sh
. "${release_script}"

if [ -z "${gitlab_release}" ]; then
  echo "Error: could not find valid tag like *-vX.Y at branch HEAD"
  exit 1
fi

# ${gitlab_release} is the git tag the release was cut from, which is also the
# tag the images were pushed under: the Octez distribution and the EVM node
# each promote images built from their own release tag. No job that runs this
# script publishes under another product's prefix, so there is nothing to
# recompute here.
source_tag="${gitlab_release}"

exec "${current_dir}/docker-promote.sh" --source-tag "${source_tag}" --target-tag "${target_tag}" --skip-per-arch-tags
