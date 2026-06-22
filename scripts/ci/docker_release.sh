#!/usr/bin/env bash

set -eu

# Read environment variables written by 'docker_image_names.sh'
# (via docker_initialize.sh --image-names) in 'before_script'.
. scripts/ci/docker.env

# POC-temp: build the Octez Docker distribution FROM the static "alpine-*"
# CI images (alpine-build, alpine-runtime; see Tezos_ci.Images.CI).
ci_image_name="${GCP_REGISTRY}/${CI_PROJECT_NAMESPACE}/tezos"
# POC-temp: pin to a known build of the alpine-* images (produced by a
# previous images.alpine-ci-all run on 8281-build-alpine-ci-images), so this
# resolves while the "build" and "use" steps live on separate stacked
# branches. Keep in sync with Tezos_ci.Images.CI.mk_alpine_ci_image.
ci_image_version="8281-build-alpine-ci-images-7d96bf05"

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

# POC-temp: only validate that the distribution images build (and pass the
# smoke test above) from the static alpine-* images. Skip the publish/sign
# steps, which need the real release registry and signing infrastructure.
# Push minimal, bare and debug images
# ./scripts/ci/docker_push_all.sh

# Sign images
# ./scripts/ci/docker_sign.sh

# Verify signature
# ./scripts/ci/docker_verify_signature.sh
