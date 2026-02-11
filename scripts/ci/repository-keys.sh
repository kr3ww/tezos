#!/bin/bash
#
# Retrieve, configure, and import GPG keys for package dual-signing.
#
# On protected branches (tezos namespace):
#   1. Fetch the last two private subkeys from GCP Secret Manager.
#   2. Import them into the GPG keyring and extract key IDs.
#   3. Determine if both subkeys share the same master key.
#   4. Fetch passphrase(s): one if same master, two if different masters.
#   5. Fetch and merge the last two public keys into one file.
#
# On non-protected branches:
#   Embedded test keys from ./scripts/packaging/ are used.
#
# Expected environment variables (protected branch):
#   - GCP_SECRET_PATH_LINUX_PACKAGES_PRIVATE_KEY  (projects/PROJECT/secrets/NAME)
#   - GCP_SECRET_PATH_LINUX_PACKAGES_PASSPHRASE   (projects/PROJECT/secrets/NAME)
#   - GCP_SECRET_PATH_LINUX_PACKAGES_PUBLIC_KEY    (projects/PROJECT/secrets/NAME)
#
# Exports:
#   GPG_KEY_ID, GPG_KEY_ID_BIS,
#   GPG_PASSPHRASE, GPG_PASSPHRASE_BIS,
#   GPG_PRIVATE_KEY, GPG_PRIVATE_KEY_BIS,
#   GPG_PUBLIC_KEY (merged public key content),
#   GPG_DUAL_SIGNING ("true" or "false")
#
# Side effects:
#   - Private keys are imported into the GPG keyring (ready to sign).

set -euo pipefail

readonly SM_BASE_URL="https://secretmanager.googleapis.com/v1"
readonly CURL_MAX_TIME=30
readonly CURL_RETRIES=3

##############################################
# Helpers                                    #
##############################################

# List the N most recent ENABLED version numbers of a secret (newest first).
# Args: $1=access_token, $2=secret_base_path (no /versions), $3=count (default 2)
# Output: version numbers, one per line
list_latest_versions() {
  local token="$1" path="$2" count="${3:-2}"

  local response
  response=$(
    curl --silent --fail --show-error \
      --max-time "${CURL_MAX_TIME}" \
      --retry "${CURL_RETRIES}" \
      --header "Authorization: Bearer ${token}" \
      "${SM_BASE_URL}/${path}/versions?filter=state:ENABLED"
  ) || {
    echo "ERROR: Failed to list versions for ${path}." >&2
    return 1
  }

  echo "${response}" | jq -r --argjson n "${count}" \
    '[.versions[]
      | select(.state == "ENABLED")
      | (.name | split("/") | last | tonumber)
     ] | sort | reverse | .[:$n] | .[]'
}

# Fetch a secret at a specific version.
# Args: $1=access_token, $2=secret_base_path, $3=version
# Output: decoded secret value on stdout
fetch_secret() {
  local token="$1" path="$2" version="$3"
  "./scripts/ci/gcp_sm_get_secret.sh" "${token}" "${path}/versions/${version}"
}

# Import a base64-encoded GPG private key and return the signing subkey ID.
# Args: $1=base64_encoded_key
# Output: subkey ID (or primary key ID if no subkey)
import_gpg_key() {
  local key_b64="$1"

  # Import and capture the key fingerprint from GPG output
  local import_output
  import_output=$(echo "${key_b64}" | base64 --decode | gpg --batch --import -- 2>&1)

  # Extract the signing subkey ID from the keyring
  # Look for ssb (secret subkey) first, fall back to sec (primary)
  local fpr
  fpr=$(echo "${import_output}" | grep -oP '[A-F0-9]{40}' | head -1)

  local colons
  colons=$(gpg --list-secret-keys --with-colons "${fpr}" 2> /dev/null)

  local key_id
  key_id=$(echo "${colons}" | awk -F: '/^ssb/ { print $5; exit }')
  if [[ -z "${key_id}" ]]; then
    key_id=$(echo "${colons}" | awk -F: '/^sec/ { print $5; exit }')
  fi

  echo "${key_id}"
}

# Get the master key fingerprint for a given key ID.
# Args: $1=key_id
# Output: master fingerprint
get_master_fingerprint() {
  local key_id="$1"
  gpg --list-secret-keys --with-colons "${key_id}" 2> /dev/null |
    awk -F: '/^fpr/ { print $10; exit }'
}

##############################################
# Initialize exports                         #
##############################################

export GPG_KEY_ID=""
export GPG_KEY_ID_BIS=""
export GPG_PASSPHRASE=""
export GPG_PASSPHRASE_BIS=""
export GPG_PRIVATE_KEY=""
export GPG_PRIVATE_KEY_BIS=""
export GPG_PUBLIC_KEY=""
export GPG_DUAL_SIGNING="false"

##############################################
# Protected branch: full key retrieval       #
##############################################

if [[ "${CI_PROJECT_NAMESPACE}" == "tezos" ]] && [[ "${CI_COMMIT_REF_PROTECTED}" == "true" ]]; then

  echo "Protected branch — fetching GPG keys from GCP Secret Manager..." >&2

  # Validate required secret paths
  for var in GCP_SECRET_PATH_LINUX_PACKAGES_PRIVATE_KEY \
    GCP_SECRET_PATH_LINUX_PACKAGES_PASSPHRASE \
    GCP_SECRET_PATH_LINUX_PACKAGES_PUBLIC_KEY; do
    if [[ -z "${!var:-}" ]]; then
      echo "ERROR: Required variable '${var}' is not set." >&2
      exit 1
    fi
  done

  # Disable debug to prevent leaking tokens/secrets
  { set +x; } 2> /dev/null

  export GPG_TTY=/dev/console

  # --- Authenticate via WIF ---
  ACCESS_TOKEN=$(./scripts/ci/gcp_get_access_token.sh) || {
    echo "ERROR: Failed to obtain GCP access token." >&2
    exit 1
  }

  ##############################################
  # Step 1: Retrieve and import private keys   #
  ##############################################

  echo "Fetching private key versions..." >&2

  mapfile -t PRIV_VERSIONS < <(
    list_latest_versions "${ACCESS_TOKEN}" "${GCP_SECRET_PATH_LINUX_PACKAGES_PRIVATE_KEY}" 2
  )

  if [[ ${#PRIV_VERSIONS[@]} -eq 0 ]]; then
    echo "ERROR: No enabled private key versions found." >&2
    exit 1
  fi

  # Fetch and import primary key
  GPG_PRIVATE_KEY=$(fetch_secret "${ACCESS_TOKEN}" \
    "${GCP_SECRET_PATH_LINUX_PACKAGES_PRIVATE_KEY}" "${PRIV_VERSIONS[0]}")
  GPG_KEY_ID=$(import_gpg_key "${GPG_PRIVATE_KEY}")
  echo "Imported private key version ${PRIV_VERSIONS[0]} — key ID: ${GPG_KEY_ID}" >&2

  # Fetch and import second key if available
  HAS_SECOND_KEY=false
  if [[ ${#PRIV_VERSIONS[@]} -ge 2 ]]; then
    GPG_PRIVATE_KEY_BIS=$(fetch_secret "${ACCESS_TOKEN}" \
      "${GCP_SECRET_PATH_LINUX_PACKAGES_PRIVATE_KEY}" "${PRIV_VERSIONS[1]}")
    GPG_KEY_ID_BIS=$(import_gpg_key "${GPG_PRIVATE_KEY_BIS}")
    echo "Imported private key version ${PRIV_VERSIONS[1]} — key ID: ${GPG_KEY_ID_BIS}" >&2
    HAS_SECOND_KEY=true
  else
    echo "Only one private key version available — dual signing disabled." >&2
  fi

  ##############################################
  # Step 2: Determine master key relationship  #
  ##############################################

  SAME_MASTER=false
  if [[ "${HAS_SECOND_KEY}" == "true" ]]; then
    MASTER_FPR_1=$(get_master_fingerprint "${GPG_KEY_ID}")
    MASTER_FPR_2=$(get_master_fingerprint "${GPG_KEY_ID_BIS}")

    if [[ "${MASTER_FPR_1}" == "${MASTER_FPR_2}" ]]; then
      SAME_MASTER=true
      echo "Both subkeys share the same master key." >&2
    else
      echo "Subkeys have different master keys." >&2
    fi

    GPG_DUAL_SIGNING="true"
  fi

  ##############################################
  # Step 3: Retrieve passphrases               #
  ##############################################

  echo "Fetching passphrases..." >&2

  GPG_PASSPHRASE=$(fetch_secret "${ACCESS_TOKEN}" \
    "${GCP_SECRET_PATH_LINUX_PACKAGES_PASSPHRASE}" "latest")

  if [[ "${HAS_SECOND_KEY}" == "true" ]]; then
    if [[ "${SAME_MASTER}" == "true" ]]; then
      GPG_PASSPHRASE_BIS="${GPG_PASSPHRASE}"
      echo "Same master key — reusing latest passphrase for both keys." >&2
    else
      mapfile -t PASS_VERSIONS < <(
        list_latest_versions "${ACCESS_TOKEN}" "${GCP_SECRET_PATH_LINUX_PACKAGES_PASSPHRASE}" 2
      )
      if [[ ${#PASS_VERSIONS[@]} -lt 2 ]]; then
        echo "WARNING: Different master keys but only one passphrase version — falling back to single signing." >&2
        GPG_PRIVATE_KEY_BIS=""
        GPG_KEY_ID_BIS=""
        GPG_PASSPHRASE_BIS=""
        HAS_SECOND_KEY=false
        GPG_DUAL_SIGNING="false"
      else
        GPG_PASSPHRASE_BIS=$(fetch_secret "${ACCESS_TOKEN}" \
          "${GCP_SECRET_PATH_LINUX_PACKAGES_PASSPHRASE}" "${PASS_VERSIONS[1]}")
        echo "Different master keys — fetched previous passphrase (version ${PASS_VERSIONS[1]})." >&2
      fi
    fi
  fi

  ##############################################
  # Step 4: Retrieve and merge public keys     #
  ##############################################

  echo "Fetching and merging public keys..." >&2

  mapfile -t PUB_VERSIONS < <(
    list_latest_versions "${ACCESS_TOKEN}" "${GCP_SECRET_PATH_LINUX_PACKAGES_PUBLIC_KEY}" 2
  )

  if [[ ${#PUB_VERSIONS[@]} -eq 0 ]]; then
    echo "ERROR: No enabled public key versions found." >&2
    exit 1
  fi

  PUB_KEY_LATEST=$(fetch_secret "${ACCESS_TOKEN}" \
    "${GCP_SECRET_PATH_LINUX_PACKAGES_PUBLIC_KEY}" "${PUB_VERSIONS[0]}")

  GPG_MERGED_PUBLIC_KEYS="${PUB_KEY_LATEST}"

  if [[ ${#PUB_VERSIONS[@]} -ge 2 ]]; then
    PUB_KEY_PREV=$(fetch_secret "${ACCESS_TOKEN}" \
      "${GCP_SECRET_PATH_LINUX_PACKAGES_PUBLIC_KEY}" "${PUB_VERSIONS[1]}")
    GPG_MERGED_PUBLIC_KEYS="${GPG_MERGED_PUBLIC_KEYS}
${PUB_KEY_PREV}"
    echo "Merged public keys from versions ${PUB_VERSIONS[0]} and ${PUB_VERSIONS[1]}." >&2
  else
    echo "Only one public key version available." >&2
  fi

  GPG_PUBLIC_KEY="${GPG_MERGED_PUBLIC_KEYS}"

##############################################
# Non-protected branch: test keys            #
##############################################

else
  echo "Non-protected branch — using embedded test keys." >&2

  export GPG_TTY=/dev/console

  GPG_KEY_ID="24EA481996EB8138"
  GPG_PASSPHRASE="07cde771b39a4ed394864baa46126b"
  GPG_PRIVATE_KEY=$(cat ./scripts/packaging/test_repo_private.key)
  GPG_PUBLIC_KEY=$(cat "./scripts/packaging/package-signing-key.asc")

  # Import test key into GPG keyring
  echo "${GPG_PRIVATE_KEY}" | base64 --decode | gpg --batch --import -- 2> /dev/null
  echo "Test key imported into GPG keyring." >&2
fi

##############################################
# Export all variables                       #
##############################################

export GPG_KEY_ID
export GPG_KEY_ID_BIS
export GPG_PASSPHRASE
export GPG_PASSPHRASE_BIS
export GPG_PRIVATE_KEY
export GPG_PRIVATE_KEY_BIS
export GPG_PUBLIC_KEY
export GPG_DUAL_SIGNING

echo "GPG keys configured (dual_signing=${GPG_DUAL_SIGNING})." >&2
