#!/bin/bash
set -eu

# This script modifies .gitattributes to add an 'export-ignore'
# attribute to all paths that are not included in
# script-inputs/octez-source-content. It expects that paths in
# octez-source-content do not have trailing slashes.
#
# A path of octez-source-content can be nested, such as
# [vendors/ledgerwallet-tezos]. Its parent directories are then kept, and
# their other entries are ignored unless they are listed too.

# shellcheck source=./scripts/releases/octez-release.sh
. ./scripts/releases/octez-release.sh

kept="$(sort -u "${octez_source_content}")"

# The directories to restrict: the root, and every directory that is a
# strict ancestor of a kept path.
restricted="$({
  echo .
  for path in $kept; do
    while [ "$(dirname "$path")" != "." ]; do
      path="$(dirname "$path")"
      echo "$path"
    done
  done
} | sort -u)"

# Adds export-ignore for each part of the repo that is not part of octez
for dir in $restricted; do
  # A kept directory is exported as a whole, whatever else is listed below it.
  if echo "$kept" | grep -qxF "$dir"; then
    continue
  fi
  ignore="$(comm -2 -3 \
    <(find "$dir" -mindepth 1 -maxdepth 1 | sed 's|^\./||' | sort) \
    <(printf '%s\n%s\n' "$kept" "$restricted" | sort -u))"
  for e in $ignore; do
    # Note that $e must not have a trailing slash for the attribute to
    # take hold. The path $e must be prefixed by a slash, to anchor
    # the path at the root.
    echo "/$e export-ignore" >> ./.gitattributes
  done
done
