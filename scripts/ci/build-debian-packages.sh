#!/bin/sh
set -e

. scripts/version.sh
. scripts/releases/octez-release.sh

BUILDDIR=$(pwd)
export BLST_PORTABLE=true

# fetch tags for releases
git fetch -q --tags

# link the dependencies files in the build directory. -sfn makes this idempotent
# (the reproducibility check invokes the script several times in the same job)
# and also guarantees the link points at the expected directory even if a stale
# _opam symlink is already present.
ln -sfn /root/tezos/_opam _opam

# Build octez debian packages
scripts/packaging/build-deb-local.sh "$1"

# Move the debian package to be packed as artifacts
mkdir -p "$BUILDDIR/packages/$DISTRIBUTION/$RELEASE"
cp -va scripts/packaging/*.deb "$BUILDDIR/packages/$DISTRIBUTION/$RELEASE"

# Also build the keyring with the embedded test keys, for the installation
# tests: they sign the repository they install from with the test keys on
# every ref (scripts/ci/test_apt_repo.sh), so the keyring they install must
# carry those keys, where the keyring built above carries the production
# keys on protected refs. On an unprotected ref both builds are the same
# package. The changelog is restored first: build-keyring-deb.sh adds its
# entry to it in place, and debchange refuses a version lower than the
# one on top.
if [ "$1" = "keyring" ]; then
  git checkout -- scripts/packaging/octez-archive-keyring/debian/changelog
  rm -f scripts/packaging/*.deb
  (
    export GPG_TEST_KEYS=true
    export CI_COMMIT_REF_PROTECTED="${CI_COMMIT_REF_PROTECTED:-false}"
    # shellcheck source=scripts/ci/repository-keys.sh
    . ./scripts/ci/repository-keys.sh
    ./scripts/ci/build-keyring-deb.sh
  )
  mkdir -p "$BUILDDIR/packages/test-keyring"
  cp -va scripts/packaging/*.deb "$BUILDDIR/packages/test-keyring"
fi
