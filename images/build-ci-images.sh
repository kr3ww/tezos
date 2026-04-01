#!/bin/sh
#
# Build images for CI jobs
#
# Reads the following environment variables:
#  - 'DOCKER_FORCE_BUILD': set by the operator
#  - 'ARCH'
#  - 'CI_COMMIT_REF_SLUG': set by GitLab CI
#  - 'CI_DEFAULT_BRANCH': set by GitLab CI
#  - 'CI_PIPELINE_ID': set by GitLab CI
#  - 'CI_PIPELINE_URL': set by GitLab CI
#  - 'CI_JOB_ID': set by GitLab CI
#  - 'CI_JOB_URL': set by GitLab CI
#  - 'CI_COMMIT_SHA': set by GitLab CI
#

set -eu

if [ -n "${TRACE:-}" ]; then set -x; fi

ARCHITECTURE=${1:?"Architecture missing"}
PLATFORM="linux/${ARCHITECTURE}"
IMAGE_TAG="${CI_COMMIT_REF_SLUG}-${CI_COMMIT_SHORT_SHA}-${ARCHITECTURE}"

docker buildx create --driver docker-container --use --name tezos || echo "Warning: Docker builder instance already exists"

# FIXME So far we only need alpine_version
. ./scripts/version.sh

for target in runtime monitoring prebuild build test e2etest release-page; do

  SHORT_IMAGE_NAME=${target}
  IMAGE_NAME="alpine-${SHORT_IMAGE_NAME}"
  DOCKERFILE="images/ci/Dockerfile.${SHORT_IMAGE_NAME}"
  # If in a protected branch, GCP_REGISTRY should point to the protected registry
  # TODO use FULL_IMAGE_TAG in cache-from and cache-to below
  FULL_IMAGE_TAG="${GCP_REGISTRY}/$CI_PROJECT_NAMESPACE/tezos/${IMAGE_NAME}:${IMAGE_TAG}"

  # shellcheck disable=SC2046
  docker buildx build --push \
    --platform "$PLATFORM" \
    --provenance=false \
    --label "com.tezos.build-pipeline-id"="${CI_PIPELINE_ID}" \
    --label "com.tezos.build-pipeline-url"="${CI_PIPELINE_URL}" \
    --label "com.tezos.build-job-id"="${CI_JOB_ID}" \
    --label "com.tezos.build-job-url"="${CI_JOB_URL}" \
    --label "com.tezos.build-tezos-revision"="${CI_COMMIT_SHA}" \
    --cache-from="type=registry,ref=${GCP_REGISTRY}/$CI_PROJECT_NAMESPACE/tezos/${IMAGE_NAME}:${IMAGE_TAG}-cache" \
    --cache-from="type=registry,ref=${GCP_PROTECTED_REGISTRY}/tezos/tezos/${IMAGE_NAME}:${IMAGE_TAG}" \
    --cache-to="type=registry,ref=${GCP_REGISTRY}/$CI_PROJECT_NAMESPACE/tezos/${IMAGE_NAME}:${IMAGE_TAG}-cache" \
    --secret "id=npm_token,src=/tmp/npm_token.txt" \
    --build-arg=BUILDKIT_INLINE_CACHE=1 \
    --build-arg IMAGE="${IMAGE_NAME}:${IMAGE_TAG}" \
    --build-arg BUILD_IMAGE="alpine:${alpine_version}" \
    --build-arg APT_PROXY="${APT_PROXY_DEB:-}" \
    --build-arg NPM_REGISTRY_DOMAIN="${NPM_REGISTRY_DOMAIN:-}" \
    --build-arg NPM_REGISTRY="${NPM_REGISTRY:-}" \
    --build-arg DOCKER_VERSION="${DOCKER_VERSION:-}" \
    --build-arg GCLOUD_VERSION="${GCLOUD_VERSION:-}" \
    --build-arg HADOLINT_VERSION="${HADOLINT_VERSION:-}" \
    --build-arg REGCTL_VERSION="${REGCTL_VERSION:-}" \
    --tag "${FULL_IMAGE_TAG}" \
    $(if [ "${DOCKER_FORCE_BUILD:-false}" = "true" ]; then echo "--no-cache"; fi) \
    -f "$DOCKERFILE" images/ci
done
