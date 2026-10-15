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
echo "DOCKER_IMAGE_TAG_PRODUCT=${DOCKER_IMAGE_TAG_PRODUCT:-}"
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

# Product discriminator. A single git tag can build several products: an
# [octez_major_release_tag] pipeline runs both the Octez distribution's docker
# jobs and the smart rollup node's. The tag below is derived from
# CI_COMMIT_REF_NAME and docker_image_name above from CI_PROJECT_PATH, so
# without a discriminator both products resolve to the very same references
# and the job that finishes last silently overwrites the other's tags.
#
# Set per product in the job definitions to that product's own name, e.g.
# [octez-smart-rollup-node]; empty for the Octez distribution, which keeps the
# bare release tag.
docker_image_tag_product="${DOCKER_IMAGE_TAG_PRODUCT:-}"

# Name a ref after the product it builds, following the convention of the
# products' own release tags: <product>-v<version>, not <ref>-<product>.
apply_tag_product() {
  _ref="${1}"

  if [ -z "${docker_image_tag_product}" ]; then
    echo "${_ref}"
    return
  fi

  case "${_ref}" in
  "${docker_image_tag_product}"-*)
    # A dedicated release tag, already named after this product
    # (octez-smart-rollup-node-v26.0): the git tag alone identifies it, so
    # there is nothing to disambiguate and nothing to add. Appending here
    # would rename the images users already pull.
    echo "${_ref}"
    ;;
  octez-*)
    # A shared Octez release tag (octez-v26.0). Swap the generic [octez] for
    # the product: octez-smart-rollup-node-v26.0.
    echo "${docker_image_tag_product}-${_ref#octez-}"
    ;;
  *)
    # Anything else -- a branch name, a non-release tag -- just gets named.
    echo "${docker_image_tag_product}-${_ref}"
    ;;
  esac
}

if [ -n "${image_tag}" ]; then
  docker_image_tag=$(apply_tag_product "${image_tag}")
else
  docker_image_tag=$(apply_tag_product "${CI_COMMIT_REF_NAME}")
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
