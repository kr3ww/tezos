#!/bin/sh
#
# Sign the releasing docker image(s) using Cosign.
# Usage:
# - '$0 <IMAGE:TAG>' this script will sign the provided image reference
# - '$0 <IMAGE:TAG> recursive' this script will sign the provided image reference
# and its layers or its sub-images in case of multi-arch images
# - Without arguments, this script will sign all docker images listed in docker_images.
#
# Reads the following environment variables:
#  - 'GCP_SIGNER_SERVICE_ACCOUNT': signer service account key file encoded
#     in base64, set by GitLab CI
#  - 'GCP_SIGN_KEY': key used for signing, format:
#     `gcpkms://projects/<GCP_PROJECT_CONTAINING_THE_KEY_PAIR>/locations/<LOCATION>/keyRings/<KEYRING_NAME>/cryptoKeys/<KEY_NAME>/versions/<KEY_VERSION>`,
#     set by GitLab CI

set -eu

# Check if argument is valid
if [ $# -gt 2 ]; then
  echo "Usage: $0 [<IMAGE:TAG>] [recursive]"
  exit 1
fi
if [ $# -gt 0 ]; then
  # Extract IMAGE and TAG from argument when provided
  IMAGE="${1%:*}"
  TAG="${1##*:}"
  # Check the result
  if [ "$1" = "${IMAGE}" ] || [ -z "${IMAGE}" ] || [ -z "${TAG}" ]; then
    echo "Format error: When needed, the first optional argument must respect <IMAGE:TAG> format"
    echo "Usage: $0 [<IMAGE:TAG>] [recursive]"
    exit 1
  fi
  # 'recursive' argument needed for multi-arch images
  if [ $# -eq 2 ] && [ "$2" != "recursive" ]; then
    echo "Error: When needed, the second optional argument can only be 'recursive'"
    echo "Usage: $0 [<IMAGE:TAG>] [recursive]"
    exit 1
  fi
fi

# Auth signer service account
echo "${GCP_SIGNER_SERVICE_ACCOUNT}" | base64 -d > signer_sa.json
gcloud auth activate-service-account --key-file=signer_sa.json
gcloud auth configure-docker us-central1-docker.pkg.dev
gcloud auth print-access-token | docker login -u oauth2accesstoken --password-stdin https://us-central1-docker.pkg.dev
export GOOGLE_APPLICATION_CREDENTIALS=signer_sa.json

# Install cosign
apk add --update cosign
cosign version

# Usage: sign_image <IMAGE> <TAG> [recursive]
sign_image() {
  # Get image digest (better than tag for precision)
  IMAGE_DIGEST="$1@$(docker buildx imagetools inspect "$1:$2" --format "{{json .Manifest}}" | jq -r '.digest')"
  echo "Image digest: ${IMAGE_DIGEST}"

  # Sign image with cosign
  # --recursive is needed to sign all included images and not only the manifest list for multi-arch images
  if [ $# -eq 3 ] && [ "$3" = "recursive" ]; then
    cosign sign --key "${GCP_SIGN_KEY}" "${IMAGE_DIGEST}" --recursive -y
  else
    cosign sign --key "${GCP_SIGN_KEY}" "${IMAGE_DIGEST}" -y
  fi

  # Get the location of image signature as reference
  IMAGE_SIGNATURE_LOCATION=$(cosign triangulate "${IMAGE_DIGEST}")
  echo "Image signature location: ${IMAGE_SIGNATURE_LOCATION}"
}

case $# in
1)
  sign_image "${IMAGE}" "${TAG}"
  ;;
2)
  sign_image "${IMAGE}" "${TAG}" recursive
  ;;
*)
  # Get context
  current_dir=$(cd "$(dirname "${0}")" && pwd)
  # shellcheck source=./scripts/ci/docker.sh
  . "${current_dir}/docker.sh"

  # Loop over images in $docker_images and use $DOCKER_IMAGE_TAG as tag
  for docker_image in ${docker_images}; do
    sign_image "${docker_image}" "${DOCKER_IMAGE_TAG}"
  done
  ;;
esac

# Remove credentials
rm signer_sa.json
