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

# The source images were pushed under the tag computed by
# docker_image_names.sh, which names the tag after DOCKER_IMAGE_TAG_PRODUCT to
# discriminate between the products a single pipeline can publish.
# ${gitlab_release} is recomputed from the git tag here, so it has to go
# through the same naming or the promotion looks for images that were never
# pushed. Empty for the Octez distribution, which publishes under the bare
# release tag.
source_tag="${gitlab_release}"
if [ -n "${DOCKER_IMAGE_TAG_PRODUCT:-}" ]; then
  case "${source_tag}" in
  "${DOCKER_IMAGE_TAG_PRODUCT}"-*) ;;
  octez-*) source_tag="${DOCKER_IMAGE_TAG_PRODUCT}-${source_tag#octez-}" ;;
  *) source_tag="${DOCKER_IMAGE_TAG_PRODUCT}-${source_tag}" ;;
  esac
fi

exec "${current_dir}/docker-promote.sh" --source-tag "${source_tag}" --target-tag "${target_tag}" --skip-per-arch-tags
