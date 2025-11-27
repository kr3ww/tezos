#!/bin/sh
#
# Sign the releasing multi-arch docker image using Cosign.
# This script is needed because multi-arch image needs to be recursive
# to sign not only the manifest list but also its underlying images.
#
# Reads the following environment variables:
#  - 'GCP_SIGNER_SERVICE_ACCOUNT': signer service account key file encoded
#     in base64, set by GitLab CI
#  - 'GCP_SIGN_KEY': key used for signing, format:
#     `gcpkms://projects/<GCP_PROJECT_CONTAINING_THE_KEY_PAIR>/locations/<LOCATION>/keyRings/<KEYRING_NAME>/cryptoKeys/<KEY_NAME>/versions/<KEY_VERSION>`,
#     set by GitLab CI

set -eu

# Get image ref if provided
if [ $# -eq 0 ]; then
  echo "Error: No image provided."
  echo "Usage: $0 <IMAGE:TAG>"
  exit 1
fi
IMAGE_REF="$1"

# Auth signer service account
echo "${GCP_SIGNER_SERVICE_ACCOUNT}" | base64 -d > signer_sa.json
gcloud auth activate-service-account --key-file=signer_sa.json
gcloud auth configure-docker us-central1-docker.pkg.dev
gcloud auth print-access-token | docker login -u oauth2accesstoken --password-stdin https://us-central1-docker.pkg.dev
export GOOGLE_APPLICATION_CREDENTIALS=signer_sa.json

# Install cosign
apk add --update cosign
cosign version

# Get multi-arch image digest (better than tag for precision)
IMAGE_DIGEST="${IMAGE_REF}@$(docker buildx imagetools inspect "${IMAGE_REF}" --format "{{json .Manifest}}" | jq -r '.digest')"
echo "Image digest: ${IMAGE_DIGEST}"

# Sign multi-arch image with cosign
# --recursive is needed to sign all included images and not only the manifest list
cosign sign --key "${GCP_SIGN_KEY}" "${IMAGE_DIGEST}" --recursive -y

# Get the location of image signature as reference
IMAGE_SIGNATURE_LOCATION=$(cosign triangulate "${IMAGE_DIGEST}")
echo "Image signature location: ${IMAGE_SIGNATURE_LOCATION}"

# Remove credentials
rm signer_sa.json
