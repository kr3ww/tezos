#!/bin/sh

## Sourceable file with common variables for Octez Docker distribution.
##
## This file expands DOCKER_IMAGE_NAME (set by docker_image_names.sh
## via docker.env) into concrete image names for the debug, bare, and
## minimal variants. It is ONLY used by Octez distribution scripts:
##   docker_release.sh, docker_merge_manifests.sh,
##   docker_sign.sh, docker_verify_signature.sh,
##   docker_promote_to_latest.sh, docker_promote_to_version.sh
##
## CI image jobs, base image jobs, and other non-distribution jobs
## do NOT source this file.

## Docker image names

# shellcheck disable=SC2034
docker_build_image="${DOCKER_IMAGE_NAME}build"

# Shell parameter expansion: %? trims the last character of variable DOCKER_IMAGE_NAME
docker_images="${DOCKER_IMAGE_NAME}debug ${DOCKER_IMAGE_NAME}bare ${DOCKER_IMAGE_NAME%?}"

# DOCKER_EXTRA_IMAGE_NAME is set by docker_image_names.sh when
# DOCKER_PUSH_TO_GITLAB_REGISTRY is true, and empty otherwise. Appending its
# variants here is what makes every consumer of $docker_images -- the manifest
# merge, the signing, the signature and attestation verification, the promotion
# -- cover the additional registry without further changes.
# shellcheck disable=SC2034
if [ -n "${DOCKER_EXTRA_IMAGE_NAME:-}" ]; then
  docker_images="${docker_images} ${DOCKER_EXTRA_IMAGE_NAME}debug ${DOCKER_EXTRA_IMAGE_NAME}bare ${DOCKER_EXTRA_IMAGE_NAME%?}"
fi

## Multi-stage docker images: target for each image (match docker_images order)

# shellcheck disable=SC2034
docker_targets='debug bare minimal'

## Multi-arch docker images

# shellcheck disable=SC2034
docker_architectures='amd64 arm64'
