#!/bin/sh
set -eu

DOCKERFILE=${1:?"Dockerfile missing"}

# Emulated compilation via QEMU to build in one go multi-platform messages
# We cannot make this installation permanent inside the GitLab executor GCP image yet
# https://github.com/tonistiigi/binfmt/issues/75
BINFMT_VERSION=9.2.2-52
docker run --privileged --rm "tonistiigi/binfmt:qemu-v${BINFMT_VERSION}" --install "arm64"
docker buildx create --driver docker-container --use --name tezos || echo "Warning: Docker builder instance already exists"

echo "Building images to GCP registries ..."
# RELEASE is set in the CI job

PRODUCED_IMAGE=${PRODUCED_IMAGE:?"Produced image: name (with tag) missing"}
gcp="${GCP_REGISTRY}/$CI_PROJECT_NAMESPACE/tezos/$PRODUCED_IMAGE-${CI_COMMIT_REF_SLUG}-${CI_COMMIT_SHORT_SHA}"
gcp_generic="${GCP_REGISTRY}/$CI_PROJECT_NAMESPACE/tezos/$PRODUCED_IMAGE-${CI_COMMIT_REF_SLUG}"
# can probably be removed?
#protected_gcp="${GCP_PROTECTED_REGISTRY}/tezos/tezos/$PRODUCED_IMAGE"

echo "PRODUCED_IMAGE=${PRODUCED_IMAGE}"
echo "gcp=${gcp}"
echo "gcp_generic=${gcp_generic}"
echo "PLATFORM=$PLATFORM"

echo "BASE_IMAGE=${BASE_IMAGE}"
BASE_IMAGE=${BASE_IMAGE:?"Base image: name (with tag) missing"}

# add line
#   --cache-from="type=registry,ref=${protected_gcp}" \
#   $(if [ "$CI_COMMIT_REF_PROTECTED" = "true" ]; then echo "--tag=${protected_gcp}"; fi) \
# in call to docker buildx if protected_gcp reinstated
# shellcheck disable=SC2046
docker buildx build --push \
  --platform "linux/amd64,linux/arm64" \
  --provenance=false \
  --label "com.tezos.build-pipeline-id"="${CI_PIPELINE_ID}" \
  --label "com.tezos.build-pipeline-url"="${CI_PIPELINE_URL}" \
  --label "com.tezos.build-job-id"="${CI_JOB_ID}" \
  --label "com.tezos.build-job-url"="${CI_JOB_URL}" \
  --label "com.tezos.build-tezos-revision"="${CI_COMMIT_SHA}" \
  --cache-from="type=registry,ref=${gcp_generic}-cache" \
  --cache-to="type=registry,ref=${gcp_generic}-cache" \
  --secret "id=npm_token,src=/tmp/npm_token.txt" \
  --build-arg=BUILDKIT_INLINE_CACHE=1 \
  --build-arg BASE_IMAGE="${BASE_IMAGE}" \
  --build-arg APT_PROXY="${APT_PROXY_DEB:-}" \
  --build-arg NPM_REGISTRY_DOMAIN="${NPM_REGISTRY_DOMAIN:-}" \
  --build-arg NPM_REGISTRY="${NPM_REGISTRY:-}" \
  --tag "${gcp}" \
  --tag "${gcp_generic}" \
  $(if [ "${DOCKER_FORCE_BUILD:-false}" = "true" ]; then echo "--no-cache"; fi) \
  -f "$DOCKERFILE" .
