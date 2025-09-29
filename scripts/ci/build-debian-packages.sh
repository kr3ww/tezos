#!/bin/sh
set -e

echo "run scripts/version.sh: $(date +%s)"
. scripts/version.sh
echo "run scripts/releases/octez-release.sh: $(date +%s)"
. scripts/releases/octez-release.sh

BUILDDIR=$(pwd)
export BLST_PORTABLE=true

# fetch tags for releases
echo "fetch tags for releases: $(date +%s)"
git fetch -q --tags

# link the dependencies files in the build directory.
echo "link the dependencies in the build dir: $(date +%s)"
ln -s /root/tezos/_opam .

# Build octez debian packages
echo "build octez debian packages: $(date +%s)"
scripts/packaging/build-deb-local.sh "$1"

# Move the debian package to be packed as artifacts
echo "Move the debian package to be packed as artifacts"
mkdir -p "$BUILDDIR/packages/$DISTRIBUTION/$RELEASE"
cp -va scripts/packaging/*.deb "$BUILDDIR/packages/$DISTRIBUTION/$RELEASE"
