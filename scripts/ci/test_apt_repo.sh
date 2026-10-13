#!/bin/sh

# Build the APT repository the installation tests install from, out of the
# packages built by the pipeline, signed with the embedded test keys, and
# print its absolute path.
#
# The tests used to install from the repository that apt_repo_<distro> had
# published to the packages bucket. The bucket of an unprotected ref is
# private, and some clones of this project keep the protected one private
# too, so the tests build the repository themselves instead, the way
# scripts/ci/create_debian_repo.sh does (scripts/ci/build_apt_repo.sh), from
# the artifacts of the build jobs:
# - packages/<DISTRIBUTION>/<RELEASE>/: the packages of the release, built by
#   oc.build-<DISTRIBUTION> for the architecture of this host;
# - packages/debian/trixie/: the data package, built by
#   oc.build-data_packages;
# - packages/test-keyring/: the keyring built with the test keys by
#   oc.build-keyring_package.
#
# The repository is signed with the test keys on every ref, protected ones
# included: the production keys only reach the jobs that publish. The keyring
# is the one built with the same keys for that purpose, the published keyring
# carrying the production keys on protected refs.
#
# Needs apt-ftparchive (apt-utils), gpg and gpg-agent.
#
# Usage: test_apt_repo.sh <DISTRIBUTION> <RELEASE> [<TARGETDIR>]
# TARGETDIR defaults to octez-repo in the current directory.

set -eu

DISTRIBUTION=${1:?usage: $0 <DISTRIBUTION> <RELEASE> [<TARGETDIR>]}
RELEASE=${2:?usage: $0 <DISTRIBUTION> <RELEASE> [<TARGETDIR>]}
TARGETDIR=${3:-"$PWD/octez-repo"}
ARCHITECTURES=${ARCHITECTURES:-$(dpkg --print-architecture)}
export ARCHITECTURES
export PREFIX=""

# The packages, laid out for build_apt_repo.sh, as links to the artifacts:
# the keyring of packages/debian/trixie/ is replaced by the test-keys one.
PACKAGES_DIR=$(mktemp -d)
export PACKAGES_DIR

# link <artifact dir> <glob> <repository dir>: link the artifacts matching
# the glob, failing if there is none.
link() {
  mkdir -p "$PACKAGES_DIR/$3"
  found=false
  for file in "$1"/$2; do
    [ -e "$file" ] || continue
    found=true
    ln -s "$PWD/$file" "$PACKAGES_DIR/$3/"
  done
  if [ "$found" != "true" ]; then
    echo "error: no $1/$2: is the artifact of the build job present?" >&2
    exit 1
  fi
}

for architecture in $ARCHITECTURES; do
  link "packages/$DISTRIBUTION/$RELEASE" "*_$architecture.deb" "$DISTRIBUTION/$RELEASE"
done
link packages/debian/trixie "octez-zcash-params_*_all.deb" debian/trixie
link packages/test-keyring "octez-archive-keyring_*_all.deb" debian/trixie

# The test keys, in a keyring of their own.
GNUPGHOME=$(mktemp -d)
export GNUPGHOME
export GPG_TEST_KEYS=true
export CI_COMMIT_REF_PROTECTED="${CI_COMMIT_REF_PROTECTED:-false}"
# shellcheck source=scripts/ci/repository-keys.sh
. ./scripts/ci/repository-keys.sh

# Only the path of the repository goes to stdout.
rm -rf "$TARGETDIR"
./scripts/ci/build_apt_repo.sh "$TARGETDIR" "$DISTRIBUTION" "$RELEASE" >&2

# apt fetches [file:] sources as the unprivileged _apt user.
chmod -R a+rX "$TARGETDIR"
echo "$TARGETDIR"
