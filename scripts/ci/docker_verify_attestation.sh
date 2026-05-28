#!/bin/sh
#
# Verify that Octez Docker image(s) carry a buildx-attached SLSA
# provenance attestation.
#
# Usage:
# - "$0 <IMAGE:TAG>" : verify the provided image reference
# - "$0"            : verify every image listed in $docker_images at
#                     the tag $DOCKER_IMAGE_TAG (loaded via docker.sh)
#
# The check is structural: it confirms the OCI index pushed by buildx
# contains at least one attestation manifest per image manifest entry
# (vnd.docker.reference.type=attestation-manifest, vnd.in-toto+json
# payload). buildkit produces this metadata at build time when
# [--provenance=mode=max] is passed to [docker buildx build --push].
#
# This guards against regressions where a build accidentally drops
# [--provenance] or runs on a builder that cannot emit attestations
# (e.g. the default [docker] driver).

set -eu

echo "Starting Docker image SLSA provenance verification..."

if [ $# -gt 1 ]; then
  echo "Usage: $0 [<IMAGE:TAG>]" >&2
  exit 1
elif [ $# -eq 1 ]; then
  IMAGE="${1%:*}"
  TAG="${1##*:}"
  if [ "$1" = "${IMAGE}" ] || [ -z "${IMAGE}" ] || [ -z "${TAG}" ]; then
    echo "Format error: argument must respect <IMAGE:TAG> format" >&2
    exit 1
  fi
fi

# Read environment variables written by 'docker_image_names.sh'
# (via docker_initialize.sh --image-names) in 'before_script'.
. scripts/ci/docker.env

verify_attestation() {
  echo "==> Inspecting OCI index for $1:$2"

  INDEX=$(docker buildx imagetools inspect "$1:$2" --raw)

  IMAGE_COUNT=$(printf '%s' "${INDEX}" |
    jq '[.manifests[]? | select(.platform.os != "unknown")] | length')
  ATTESTATION_COUNT=$(printf '%s' "${INDEX}" |
    jq '[.manifests[]?
         | select(.annotations."vnd.docker.reference.type" == "attestation-manifest")
        ] | length')

  echo "    image manifests:       ${IMAGE_COUNT}"
  echo "    attestation manifests: ${ATTESTATION_COUNT}"

  if [ "${ATTESTATION_COUNT}" -lt "${IMAGE_COUNT}" ]; then
    echo "ERROR: $1:$2 is missing SLSA provenance attestation(s)." >&2
    echo "       Expected at least one attestation per image manifest." >&2
    echo "       Did [create_docker_image.sh --push] run with" >&2
    echo "       [--provenance=mode=max] on the [tezos] builder?" >&2
    exit 1
  fi

  echo "==> SLSA provenance present on $1:$2"
}

# Verify the provided image or verify all images provided in $docker_images
if [ $# -eq 1 ]; then
  verify_attestation "${IMAGE}" "${TAG}"
else
  # Get context
  current_dir=$(cd "$(dirname "${0}")" && pwd)

  # shellcheck source=./scripts/ci/docker.sh
  . "${current_dir}/docker.sh"

  # Loop over images in $docker_images and use $DOCKER_IMAGE_TAG as tag
  for docker_image in ${docker_images}; do
    verify_attestation "${docker_image}" "${DOCKER_IMAGE_TAG}"
  done
fi

echo "Docker image SLSA provenance verification done."
