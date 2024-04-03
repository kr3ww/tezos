#!/bin/sh

set -eu

# Create the APT repository for debian packages and sign it using
# the private key available as ENV variable.

# uses :
# - scripts/packaging/Release.conf for release metadata
# - scripts/packaging/key.asc as the repository pub key

# expected env vars
# - ARCHITECTURES
# - GNUPGHOME

if [ $# -lt 2 ]; then
  echo "$0 <distribution> <releases>"
fi

# shellcheck source=./scripts/ci/octez-release.sh
. ./scripts/ci/octez-release.sh

ARCHITECTURES=${ARCHITECTURES:-"amd64"}
BRANCH=$CI_COMMIT_REF_NAME

distribution=${1}
shift
RELEASES=$*

# make available the private key for signing the release file
echo "$GPG_PRIVATE_KEY" | base64 --decode | gpg --batch --import --

BUCKET="$GCP_LINUX_PACKAGES_BUCKET"

oldPWD=$PWD

# if it's a release branch, then omit $BRANCH
if [ -n "${gitlab_release_no_v}" ]; then
  # It a release branch, this can be either a real or fake release
  if [ -n "${gitlab_release_rc_version}" ]; then
    # Release candidate
    TARGETDIR="public/RC/$distribution"
  else
    # Release
    TARGETDIR="public/$distribution"
  fi
else
  # Not a release branch. This can be either a normal branch or
  # a protected branch.
  TARGETDIR="public/$BRANCH/$distribution"
fi

mkdir -p "$TARGETDIR/dists"

for architecture in $ARCHITECTURES; do # amd64, arm64 ...
  for release in $RELEASES; do         # unstable, jammy, focal ...
    echo "Setting up APT repository for $distribution / $release / $architecture"

    # create the apt repository root directory and copy the public key
    cp scripts/packaging/package-signing-key.asc "$TARGETDIR/octez.asc"

    target="dists/${release}/main/binary-${architecture}"

    mkdir -p "$TARGETDIR/${target}/"
    cp -r packages/"${distribution}/${release}"/* "$TARGETDIR/${target}"

    for file in packages/"${distribution}/${release}"/*.deb; do
      cp "$file" "$TARGETDIR/${target}/"
      echo "Adding package $file to $TARGETDIR/${target}/"
    done

    cd "$TARGETDIR"
    echo "Create the Packages file"
    apt-ftparchive packages "dists/${release}" > "${target}/Packages"
    gzip -k -f "${target}/Packages"

    echo "Create the Release files using a static configuration file"
    apt-ftparchive \
      -o APT::FTPArchive::Release::Codename="$release" \
      -o APT::FTPArchive::Release::Architectures="$architecture" \
      -c "$oldPWD/scripts/packaging/Release.conf" release \
      "dists/${release}/" > "dists/${release}/Release"

    # sign the release file using GPG. Since gpg is run in a script we need to set
    # some variables and extra options to make it work. The InRelease file contains
    # both the gpg signature and the content of the Release file.
    echo "Sign the release file"
    echo "$GPG_PASSPHRASE" |
      gpg --batch --passphrase-fd 0 --pinentry-mode loopback \
        -u "$GPG_KEY_ID" --clearsign \
        -o "dists/${release}/InRelease" "dists/${release}/Release"
  done
  # back to base
  cd "$oldPWD"
done

if [ "$CI_COMMIT_REF_PROTECTED" = "true" ]; then
  echo "### Logging into protected repo ..."
  echo "${GCP_PROTECTED_SERVICE_ACCOUNT}" | base64 -d > protected_sa.json
  gcloud auth activate-service-account --key-file=protected_sa.json
else
  echo "### Logging into standard repo ..."
  # Nothing to do
fi

GOOGLE_OAUTH_ACCESS_TOKEN=$(gcloud auth print-access-token)
export GOOGLE_OAUTH_ACCESS_TOKEN

echo "Push to $BUCKET"

gsutil -m cp -r public/* gs://"${BUCKET}"
