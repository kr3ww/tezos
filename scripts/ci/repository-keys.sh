#!/bin/sh

set -u

# Retrieve and set the keys for package releases
#
# we export the GPG key related env vars GPG_ with the following values:
# - Keys got from GCP Secret Manager : branch is protected
# - Keys got from ./scripts/packaging/ : branch is not protected

# expected env vars
# - GCP_SECRET_PATH_GPG_LINUX_PACKAGES_KEY_ID
# - GCP_SECRET_PATH_GPG_LINUX_PACKAGES_PASSPHRASE
# - GCP_SECRET_PATH_GPG_LINUX_PACKAGES_PRIVATE_KEY
# - GCP_SECRET_PATH_GPG_LINUX_PACKAGES_PUBLIC_KEY

export GPG_KEY_ID=
export GPG_PASSPHRASE=
export GPG_PRIVATE_KEY=
export GPG_PUBLIC_KEY=

if [ "$CI_PROJECT_NAMESPACE" = "tezos" ] && [ "$CI_COMMIT_REF_PROTECTED" = "true" ]; then
  # the keys used for official releases only
  # These env vars are only available on tezos/tezos
  # and in protected branches

  # Enable OIDC Auth
  ./scripts/ci/gcp_get_access_token.sh

  # Get secrets from GCP Secret manager if exist
  ./scripts/ci/gcp_sm_get_secret.sh GPG_LINUX_PACKAGES_KEY_ID "$GCP_SECRET_PATH_GPG_LINUX_PACKAGES_KEY_ID"
  ./scripts/ci/gcp_sm_get_secret.sh GPG_LINUX_PACKAGES_PASSPHRASE "$GCP_SECRET_PATH_GPG_LINUX_PACKAGES_PASSPHRASE"
  ./scripts/ci/gcp_sm_get_secret.sh GPG_LINUX_PACKAGES_PRIVATE_KEY "$GCP_SECRET_PATH_GPG_LINUX_PACKAGES_PRIVATE_KEY"
  ./scripts/ci/gcp_sm_get_secret.sh GPG_LINUX_PACKAGES_PUBLIC_KEY "$GCP_SECRET_PATH_GPG_LINUX_PACKAGES_PUBLIC_KEY"

  if [ -f "GPG_LINUX_PACKAGES_KEY_ID.secret" ] &&
    [ -f "GPG_LINUX_PACKAGES_PASSPHRASE.secret" ] &&
    [ -f "GPG_LINUX_PACKAGES_PRIVATE_KEY.secret" ] &&
    [ -f "GPG_LINUX_PACKAGES_PUBLIC_KEY.secret" ]; then
    GPG_LINUX_PACKAGES_KEY_ID=$(cat GPG_LINUX_PACKAGES_KEY_ID.secret)
    GPG_LINUX_PACKAGES_PASSPHRASE=$(cat GPG_LINUX_PACKAGES_PASSPHRASE.secret)
    GPG_LINUX_PACKAGES_PRIVATE_KEY=$(cat GPG_LINUX_PACKAGES_PRIVATE_KEY.secret)
    GPG_LINUX_PACKAGES_PUBLIC_KEY=$(cat GPG_LINUX_PACKAGES_PUBLIC_KEY.secret)
  else
    # pre-configured GitLab vars are used as failback only
    # in case secrets stored in GCP Secret Manager are not accessible.
    echo "/!\\ Warning: Secrets stored on GCP Secret Manager are NOT available, failback key will be used. /!\\"
    GPG_LINUX_PACKAGES_KEY_ID="${GPG_LINUX_PACKAGES_FAILBACK_KEY_ID}"
    GPG_LINUX_PACKAGES_PASSPHRASE="${GPG_LINUX_PACKAGES_FAILBACK_PASSPHRASE}"
    GPG_LINUX_PACKAGES_PRIVATE_KEY="${GPG_LINUX_PACKAGES_FAILBACK_PRIVATE_KEY}"
    GPG_LINUX_PACKAGES_PUBLIC_KEY="${GPG_LINUX_PACKAGES_FAILBACK_PUBLIC_KEY}"
  fi

  export GPG_KEY_ID="${GPG_LINUX_PACKAGES_KEY_ID}"
  export GPG_PASSPHRASE="${GPG_LINUX_PACKAGES_PASSPHRASE}"
  export GPG_PRIVATE_KEY="${GPG_LINUX_PACKAGES_PRIVATE_KEY}"
  export GPG_LINUX_PACKAGES_PUBLIC_KEY="${GPG_LINUX_PACKAGES_PUBLIC_KEY}"

  # Generate public key file
  echo "$GPG_LINUX_PACKAGES_PUBLIC_KEY" > \
    ./scripts/packaging/package-signing-key-release.asc
  export GPG_PUBLIC_KEY="./scripts/packaging/package-signing-key-release.asc"
else
  # ! protected
  # This is strictly for testing
  # We embed these keys here for testing only.
  export GPG_KEY_ID="24EA481996EB8138"
  export GPG_PASSPHRASE="07cde771b39a4ed394864baa46126b"
  GPG_PRIVATE_KEY=$(cat ./scripts/packaging/test_repo_private.key)
  export GPG_PRIVATE_KEY
  export GPG_PUBLIC_KEY="./scripts/packaging/package-signing-key.asc"
fi
