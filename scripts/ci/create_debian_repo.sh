#!/bin/sh

# Create the APT repository for debian packages, sign it using
# the private key available as ENV variable for production repository
# and using the files test_repo_private_key.key and test_repo_private_key2.key
# for test repositories, and publish it to the packages bucket.
#
# The repository is built and signed by scripts/ci/build_apt_repo.sh, with
# the keys set up by scripts/ci/repository-keys.sh.

# expected env vars
# - ARCHITECTURES
# - GCP_LINUX_PACKAGES_BUCKET_UNPROTECTED / _PROTECTED (see scripts/ci/packages_bucket.inc.sh)

set -eu

if [ $# -lt 2 ]; then
  cat << EOF
Usage: $0 <DISTRIBUTION> <RELEASES..>

<DISTRIBUTION>: The linux distribution, eg. debian or ubuntu

<RELEASES>: The release of the Linux distribution, e.g. '22_04', '24_04', 'trixie'.
This argument can be repeated to build for multiple releases.

Set the ARCHITECTURES env variable of packages built for
multiple architectures are available. Eg 'amd64 arm64'
EOF
  exit 1
fi

ARCHITECTURES=${ARCHITECTURES:-"amd64"}

#The prefix used for these packages in the repository. E.g. 'next'
PREFIX=${PREFIX:-""}
# The linux distribution for which we are creating the apt repository
# E.g. 'ubuntu' or 'debian'
DISTRIBUTION=${1}
shift
# The release of the linux distribution for which
# we are creating the apt repository
# E.g. '22_04 24_04', 'trixie'
RELEASES=$*

. scripts/ci/packages_bucket.inc.sh
BUCKET="$PACKAGES_BUCKET"

. ./scripts/ci/octez-packages-version.sh

case "$RELEASETYPE" in
ReleaseCandidate | TestReleaseCandidate)
  TARGETDIR="public/$PREFIX/RC/$DISTRIBUTION"
  ;;
Beta | TestBeta)
  TARGETDIR="public/$PREFIX/BETA/$DISTRIBUTION"
  ;;
Release | TestRelease | Rebuild | TestRebuild)
  TARGETDIR="public/$PREFIX/$DISTRIBUTION"
  ;;
Master)
  TARGETDIR="public/$PREFIX/master/$DISTRIBUTION"
  ;;
SoftRelease)
  TARGETDIR="public/$PREFIX/${CI_COMMIT_TAG}/$DISTRIBUTION"
  ;;
TestBranch | TestProtectedBranch)
  TARGETDIR="public/$PREFIX/$CI_COMMIT_REF_NAME/$DISTRIBUTION"
  ;;
*)
  echo "Cannot create a repository for this branch"
  exit 1
  ;;
esac

# Retrieve and import GPG keys (keyring is ready after this)
. ./scripts/ci/repository-keys.sh

# shellcheck disable=SC2086 # RELEASES is a list
ARCHITECTURES="$ARCHITECTURES" PREFIX="$PREFIX" \
  ./scripts/ci/build_apt_repo.sh "$TARGETDIR" "$DISTRIBUTION" $RELEASES

./scripts/ci/gcp_auth.sh
GOOGLE_OAUTH_ACCESS_TOKEN=$(gcloud auth print-access-token)
export GOOGLE_OAUTH_ACCESS_TOKEN

echo "Push to $BUCKET"

# Upload content first, then the signed Release files last, so a client never
# sees a new Release before the indices it references. No -d: keep old blobs.
#
# Phase 1: mirror everything EXCEPT the signed Release files. "-x" excludes
# paths matching the regex (the indices and packages are uploaded here).
gsutil -m rsync -r -x '.*/(InRelease|Release|Release\.gpg)$' public "gs://${BUCKET}"

# Phase 2: upload the signed Release files that were excluded above.
# "find ... -exec sh -c '...' sh <args> {} +" runs one shell with the matched
# files appended as arguments; inside it, $1 is "$BUCKET" (saved to "bucket",
# then dropped with "shift") and the remaining "$@" are the files. For each
# file, "${f#public/}" strips the local "public/" prefix to get its path
# inside the bucket.
find public -type f \( -name InRelease -o -name Release -o -name Release.gpg \) \
  -exec sh -c 'bucket=$1; shift; for f do gsutil cp "$f" "gs://${bucket}/${f#public/}"; done' \
  sh "$BUCKET" {} +
