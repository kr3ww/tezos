#!/bin/bash

set -u

if [ $# -lt 2 ]; then
  cat << EOF
Usage: $0 <DISTRIBUTION> <RELEASE..>


<DISTRIBUTION>: The linux distribution, eg. debian or ubuntu

<RELEASE>: The release of the Linux distribution, e.g. 'jammy', 'focal', 'bookworm'.
This argument can be repeated to build for multiple releases.

This script will fail with exitcode 1 if lintian finds any errors.

EOF
  exit 1
fi

# Array to store failed files
FAILED_FILES=()

# Set trap to catch errors and store the failing file
trap 'FAILED_FILES+=("$file")' ERR

# The linux distribution for which we are creating the apt repository
# E.g. 'ubuntu' or 'debian'
DISTRIBUTION=${1}
shift
# The release of the linux distribution for which
# we are creating the apt repository
# E.g. '22_04', 'bookworm'
RELEASES=$*

# Debian trixie's lintian (2.122) flags bookworm's systemd units under
# /lib/systemd/system as 'aliased-location' (usr-merge), even though
# bookworm's debhelper legitimately ships them there. Suppress that tag
# for Debian only: Ubuntu's older lintian (2.117) does not know it and
# errors out on an unknown --suppress-tags argument.
# TODO: tezos/tezos!21944
# Remove this suppression once bookworm (non-usr-merged) is no longer
# supported.
suppress=""
if [ "$DISTRIBUTION" = "debian" ]; then
  suppress="--suppress-tags aliased-location"
fi

for release in $RELEASES; do # unstable, 22_04, 24_04 ...
  find "packages/${DISTRIBUTION}/${release}" -name '*amd64.deb'
done |
  parallel -j4 '
    echo "Lintian package {}"
    lintian "{}" --tag-display-limit 0 --verbose --allow-root '"$suppress"'
  '

if [ ${#FAILED_FILES[@]} -ne 0 ]; then
  echo "Lintian check failed for the following files:"
  for file in "${FAILED_FILES[@]}"; do
    echo "- $file"
  done
  exit 1
else
  echo "All clean"
  exit 0
fi
