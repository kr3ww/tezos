#!/bin/bash
#
# Display secret stored in GCP Secret Manager using a GCP Access Token
#
# Usage:
# - '$1': secret var name used later in GitLab (YOURSECRET)
# - '$2': GCP secret name that must match GCP secret resource name (projects/GCP_PROJECT_ID/secrets/SECRET_NAME)
# - '$3': secret version (latest)
#
# Reads the following environment variables:
# - 'ACCESS_TOKEN': An OIDC identity token issued by GCP WIF if successfully authenticated.
#
# Output:
# - YOURSECRET.secret: The secret value retrieved from GCP will be written in text files

set -euo pipefail  # Strict mode

if [[ "$#" -ne 3 ]] && [[ "$#" -ne 4 ]]; then
    echo "Usage: $0 YOURSECRET "projects/GCP_PROJECT_ID/secrets/yoursecret" "latest""
    exit 2
fi

echo "Getting secret stored in GCP Secret Manager..."

##############################################
# 3. Get the secret value using access token #
##############################################

SECRET_VAR="$1"
GCP_SECRET_NAME="$2"
SECRET_VERSION="$3"
# echo "Secret var: $SECRET_VAR"  # For test only: has to be removed/commented in production
# echo "GCP secret name: $GCP_SECRET_NAME"  # For test only: has to be removed/commented in production
# echo "Secret version: $SECRET_VERSION"  # For test only: has to be removed/commented in production

ACCESS_TOKEN=$(cat .ACCESS_TOKEN)
# echo "ACCESS_TOKEN: ${ACCESS_TOKEN}"  # For test only: has to be removed/commented in production

SECRET_RESPONSE=$(curl "https://secretmanager.googleapis.com/v1/${GCP_SECRET_NAME}/versions/${SECRET_VERSION}:access" \
  --header "content-type: application/json" \
  --request "GET" \
  --header "authorization: Bearer ${ACCESS_TOKEN}"
)
# echo "SECRET_RESPONSE: ${SECRET_RESPONSE}" # For test only: has to be removed/commented in production

SECRET_PAYLOAD=$(
  echo "${SECRET_RESPONSE}"| jq -er '.payload.data'
)
if [ ! $? -eq 0 ]; then
    echo "SECRET MANAGER ACCESS ERROR"
    echo "Error code: $(echo "${SECRET_RESPONSE}" | jq '.error.code')"
    echo "Error message: $(echo "${SECRET_RESPONSE}" | jq '.error.message')"
    exit 1
fi

SECRET_VALUE=$(
  echo "${SECRET_PAYLOAD}" | base64 -d
)
if [ -z "${SECRET_VALUE}" ]; then
  echo "Error ${SECRET_VAR}'s value is empty."
  exit 1
fi
echo "${SECRET_VALUE}" > "${SECRET_VAR}.secret"

# echo "${SECRET_VAR} located in ${SECRET_VAR}.secret"  # For test only: has to be removed/commented in production
# echo "${SECRET_VAR}'s value: $(cat "${SECRET_VAR}.secret")"  # For test only: has to be removed/commented in production

echo "Secret ready to use!"

exit 0
