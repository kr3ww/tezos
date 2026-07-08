#!/bin/sh
# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>

# Trigger dry-run release pipelines on a fork (default: nomadic-labs/tezos) by
# pushing a branch and tagging it with dummy Octez and/or EVM-node release tags.
#
# On a non-tezos namespace, a release tag fires the *_test / test_release
# variant of the release pipeline: a dry run that pushes no image to Docker Hub
# (images go to the GCP registry under the branch name) and moves no published
# tag. See the tag patterns in ci/bin/main.ml (Octez) and
# etherlink/ci/etherlink_ci.ml (EVM node).

set -eu

remote="nomadic-labs"
branch=""
octez_version=""
evm_node_version=""

usage() {
  cat << EOF
Usage: $0 [OPTIONS]

Push a branch to a fork and tag it with dummy release tags, triggering the
dry-run release pipelines on the fork.

Options:
  -o, --octez-version VERSION      Octez version, e.g. 999.0 -> tag octez-v999.0
                                     (also X.Y-rcN, X.Y-betaN). Omit to skip Octez.
  -e, --evm-node-version VERSION   EVM-node version, e.g. 0.00233 ->
                                     tag octez-evm-node-v0.00233. Omit to skip.
  -b, --branch BRANCH              Branch to push and tag (default: current branch).
  -r, --remote REMOTE              Fork git remote (default: nomadic-labs).
  -h, --help                       Show this help.

At least one of --octez-version / --evm-node-version is required. Requires push
access to the fork remote. Pipeline URLs are printed if 'glab' + GITLAB_TOKEN
and 'jq' are available.
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
  -o | --octez-version)
    octez_version="$2"
    shift 2
    ;;
  -e | --evm-node-version)
    evm_node_version="$2"
    shift 2
    ;;
  -b | --branch)
    branch="$2"
    shift 2
    ;;
  -r | --remote)
    remote="$2"
    shift 2
    ;;
  -h | --help)
    usage
    exit 0
    ;;
  *)
    echo "Unknown option: $1" >&2
    usage >&2
    exit 1
    ;;
  esac
done

if [ -z "$octez_version" ] && [ -z "$evm_node_version" ]; then
  echo "Error: provide at least one of --octez-version / --evm-node-version." >&2
  exit 1
fi

# Default to the current branch.
[ -n "$branch" ] || branch=$(git rev-parse --abbrev-ref HEAD)
tip=$(git rev-parse --short "$branch")

# Build the tag list, warning if a version will not match a release pattern
# (which would trigger a non-release pipeline instead).
tags=""
if [ -n "$octez_version" ]; then
  echo "$octez_version" | grep -qE '^[0-9]+\.[0-9]+(-(rc|beta)[0-9]+|-[0-9]+)?$' ||
    echo "Warning: '$octez_version' does not look like an Octez release version (X.Y[-rcN|-betaN|-N])." >&2
  tags="$tags octez-v${octez_version}"
fi
if [ -n "$evm_node_version" ]; then
  echo "$evm_node_version" | grep -qE '^[0-9]+\.[0-9]+(-(rc|pre)[0-9]+)?$' ||
    echo "Warning: '$evm_node_version' does not look like an EVM-node release version (X.Y[-rcN|-preN])." >&2
  tags="$tags octez-evm-node-v${evm_node_version}"
fi

echo "### Fork remote: $remote ($(git remote get-url "$remote"))"
echo "### Branch:      $branch ($tip)"
echo "### Tags:       $tags"

# 1. Push the branch so the tagged commit and its history exist on the fork.
echo "### Pushing branch $branch to $remote ..."
git push "$remote" "$branch"

# 2. Create the tags at the branch tip and push them (force, so the script is
#    re-runnable with the same versions).
for tag in $tags; do
  git tag -f "$tag" "$branch"
done
echo "### Pushing tags to $remote ..."
# shellcheck disable=SC2086
git push -f "$remote" $tags

# 3. Best-effort: print the triggered pipeline URLs.
if command -v glab > /dev/null 2>&1 && command -v jq > /dev/null 2>&1 && [ -n "${GITLAB_TOKEN:-}" ]; then
  project_path=$(git remote get-url "$remote" | sed -E 's#^.*[:/]([^/]+/[^/]+)$#\1#; s#\.git$##')
  project_enc=$(echo "$project_path" | sed 's#/#%2F#')
  echo "### Waiting for pipelines to appear on $project_path ..."
  sleep 15
  for tag in $tags; do
    echo "### Pipelines for tag $tag:"
    glab api "projects/${project_enc}/pipelines?ref=${tag}&per_page=3" 2> /dev/null |
      jq -r 'if type=="array" then (.[] | "  \(.status)  \(.web_url)") else "  (could not query pipelines)" end'
  done
fi
