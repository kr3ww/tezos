#!/bin/sh
set -eu

current_dir=$(cd "$(dirname "${0}")" && pwd)

# Compute Octez distribution Docker image names and tags.
# Writes DOCKER_IMAGE_NAME and DOCKER_IMAGE_TAG to docker.env.
#
# This script is ONLY needed by Octez distribution jobs that build/push
# the end-user Docker images (debug, bare, minimal). It is called by
# docker_initialize.sh --image-names (for distribution jobs) but NOT by
# docker_initialize.sh without arguments (for CI/base image jobs).

# Docker constraints on tags:
# https://docs.docker.com/engine/reference/commandline/tag/

# a simple library of functions used in multiple scripts
# shellcheck source=scripts/ci/docker_registry.inc.sh
. "$current_dir"/docker_registry.inc.sh

echo '### Input variables'
echo "CI_COMMIT_REF_NAME=${CI_COMMIT_REF_NAME}"
echo "CI_DOCKER_HUB=${CI_DOCKER_HUB:-}"
echo "CI_PROJECT_NAME=${CI_PROJECT_NAME}"
echo "CI_PROJECT_NAMESPACE=${CI_PROJECT_NAMESPACE}"
echo "IMAGE_ARCH_PREFIX=${IMAGE_ARCH_PREFIX:-}"
echo "DOCKER_IMAGE_TAG_PREFIX=${DOCKER_IMAGE_TAG_PREFIX:-}"
echo "CI_COMMIT_REF_PROTECTED=${CI_COMMIT_REF_PROTECTED:-}"

if [ "${CI_DOCKER_HUB:-}" = 'true' ] && [ "${CI_PROJECT_NAMESPACE}" = "tezos" ] && [ -n "${CI_DOCKER_AUTH:-}" ]; then
  docker_image_name="docker.io/${CI_PROJECT_PATH}-"
else
  # default docker image name prefix. For example it is used to prefix the images
  # tezos/tezos , tezos/tezos-bare, tezos/tezos-debug
  # The GCP_RELEASE_REGISTRY has a different value for protected and not
  # protected branches and it's configured in the gitlab CI
  docker_image_name="${GCP_RELEASE_REGISTRY}/${CI_PROJECT_NAMESPACE}/${CI_PROJECT_NAME}/"
fi

image_tag=""
if [ $# -eq 2 ] && [ "$1" = "--image-tag" ]; then
  image_tag="$2"
elif [ $# -ne 0 ]; then
  echo "Usage: $(basename "$0") [--image-tag TAG]" >&2
  exit 1
fi

# The product whose images this job publishes. Every Docker job declares it, so
# the reference a job produces can be read off that job's definition alone:
#
#   DOCKER_IMAGE_TAG_PREFIX=octez                    -> tezos/tezos:octez-v26.0
#   DOCKER_IMAGE_TAG_PREFIX=octez-smart-rollup-node  -> tezos/tezos:octez-smart-rollup-node-v26.0
#
# It is what keeps two products that build from a single git tag apart: an
# [octez_major_release_tag] pipeline runs the Octez distribution's Docker jobs
# and the smart rollup node's, and a job that did not say which product it is
# would resolve to the same reference as the other and silently overwrite it.
# See #8413.
#
# No job sets it yet, so for now every product keeps publishing under the bare
# ref, exactly as it does today.
docker_image_tag_prefix="${DOCKER_IMAGE_TAG_PREFIX:-}"

# Build <prefix>-<version> out of a ref.
#
# A release tag names both the product it was cut for and the version it
# carries -- octez-v26.0, octez-smart-rollup-node-v26.0 -- so the version is
# what is left once that name is dropped, and this job's prefix goes back in
# front of it. That is what keeps products sharing a tag apart.
#
# Refs that are not tags name no product and carry no version: the [master]
# branch, a merge request branch, the dated [master-YYYYMMDD] snapshot passed
# with --image-tag. They are published as they are -- [tezos/tezos:master] is
# what it has always been -- and they cannot collide, because only tag
# pipelines build more than one product from a single ref.
apply_tag_prefix() {
  _ref="${1}"

  if [ -z "${docker_image_tag_prefix}" ] || [ -z "${CI_COMMIT_TAG:-}" ]; then
    echo "${_ref}"
    return
  fi

  case "${_ref}" in
  *-v[0-9]*)
    # Drop the product the tag names, keep the version from its leading [v].
    echo "${docker_image_tag_prefix}-v${_ref##*-v}"
    ;;
  *)
    # A tag that carries no version: nothing to keep, so name it outright.
    echo "${docker_image_tag_prefix}-${_ref}"
    ;;
  esac
}

if [ -n "${image_tag}" ]; then
  docker_image_tag=$(apply_tag_prefix "${image_tag}")
else
  docker_image_tag=$(apply_tag_prefix "${CI_COMMIT_REF_NAME}")
fi
docker_image_tag=$(echo "${IMAGE_ARCH_PREFIX:-}${docker_image_tag}" | sanitizeTag)

# Write computed Docker environment variables to
# sourceable file for other shell scripts
# these are used in the
# - directly docker_release.sh
# - all scripts sourcing docker.sh and docker.env
# define debug, bare, and minimal for user images and build for the ci

echo "export DOCKER_IMAGE_NAME=${docker_image_name}" > "${current_dir}/docker.env"
echo "export DOCKER_IMAGE_TAG=${docker_image_tag}" >> "${current_dir}/docker.env"

# Print out the results to verify everything is ok:

# shellcheck source=./scripts/ci/docker.env
. "${current_dir}/docker.env"
# shellcheck source=./scripts/ci/docker.sh
. "${current_dir}/docker.sh"

echo '### Docker image names:'

echo "${docker_build_image}:${DOCKER_IMAGE_TAG}"

for docker_image in ${docker_images}; do
  echo "${docker_image}:${DOCKER_IMAGE_TAG}"
done
