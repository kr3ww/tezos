#!/usr/bin/env bash

set -eu

# Read environment variables written by 'docker_image_names.sh'
# (via docker_initialize.sh --image-names) in 'before_script'.
. scripts/ci/docker.env

# The Octez Docker distribution is built FROM the static "alpine-*" CI
# images (alpine-build, alpine-runtime; see Tezos_ci.Images.CI). They are
# built and pushed by the images.alpine-ci-all jobs under this registry path:
ci_image_name="${GCP_REGISTRY}/${CI_PROJECT_NAMESPACE}/tezos"
# and tagged with the ref/short-sha of the pipeline that built them. This
# resolves when the alpine-* images are (re)built earlier in the same
# pipeline. NB: while the "build the alpine-* images" and "use them" steps
# live on separate stacked branches, this tag does not resolve to an existing
# image; it does once the steps are combined into a single pipeline. It must
# stay in sync with the tag used by Tezos_ci.Images.CI.mk_alpine_ci_image.
ci_image_version="${CI_COMMIT_REF_SLUG}-${CI_COMMIT_SHORT_SHA}"

cd "${CI_PROJECT_DIR}" || exit 1

EXECUTABLE_FILES=${EXECUTABLE_FILES:?"Error: environment variable EXECUTABLE_FILES is empty.
Set it to e.g. 'script-inputs/released-executables'
or to 'script-inputs/released-executables script-inputs/experimental-executables'."}

# shellcheck disable=SC2086
OCTEZ_EXECUTABLES="$(cat $EXECUTABLE_FILES)"

# Build minimal, bare and debug images

# Disable the quote-warning from shellcheck so that we can pass the
# optional arguments rust_toolchain_image_{name,tag}
# shellcheck disable=SC2046
./scripts/create_docker_image.sh \
  --image-name "${DOCKER_IMAGE_NAME}" \
  --image-version "${DOCKER_IMAGE_TAG}" \
  --ci-image-name "${ci_image_name}" \
  --ci-image-version "${ci_image_version}" \
  --executables "${OCTEZ_EXECUTABLES}" \
  --commit-short-sha "${CI_COMMIT_SHORT_SHA}" \
  --docker-target "${DOCKER_BUILD_TARGET}" \
  $(if [ -n "${rust_toolchain_image_name:-}" ]; then echo "--rust-toolchain-image-name ${rust_toolchain_image_name}"; fi) \
  $(if [ -n "${rust_toolchain_image_tag:-}" ]; then echo "--rust-toolchain-image-tag ${rust_toolchain_image_tag}"; fi) \
  $(
    # GCP_SCCACHE_BUCKET is defined in the GitLab CI/CD settings.
    if [ -n "${GCP_SCCACHE_BUCKET:-}" ]; then echo "--sccache-bucket ${GCP_SCCACHE_BUCKET}"; fi
  )

# auth gitlab or dockerhub registry
# notice the different namespace for gitlab and that we remove the `-`
# Test bare image
REQUIRED_EXECUTABLES="$OCTEZ_EXECUTABLES" ./scripts/ci/docker_smoke_test.sh "${DOCKER_IMAGE_NAME}bare:${DOCKER_IMAGE_TAG}" "${CI_COMMIT_SHORT_SHA}" version

# Push minimal, bare and debug images
./scripts/ci/docker_push_all.sh

# Sign images
./scripts/ci/docker_sign.sh

# Verify signature
./scripts/ci/docker_verify_signature.sh
