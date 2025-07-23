#!/bin/bash

# -----------------------------------------------------------------------------
# check_modified_files.sh
#
# This script checks whether any files matching given file paths or glob
# patterns have been modified in the current GitLab Merge Request.
#
# It can be called multiple times within the same gitlab job with
# different combinaitons of name/patterns
#
# Usage:
#   ./check_modified_files.sh <name> <pattern1> <pattern2> ...
#
# In GitLab CI, pass patterns as:
#   variables: FILES=" src/**/*.py README.md docs/*.md"
#
# Exits with:
#   2 - if arguments are not correct
# -----------------------------------------------------------------------------

set -ue

if [ "$#" -eq 0 ]; then
  echo "❌ Error: No arguments provided."
  echo "Usage: $0 <name> <pattern1> <pattern2> ..."
  exit 2
fi

NAME=$1
shift

if [ "$#" -eq 0 ]; then
  echo "❌ Error: No file patterns provided."
  echo "Usage: $0 <name> <pattern1> <pattern2> ..."
  exit 2
fi

echo "🔍 Checking if any of these files were modified:"
for pattern in "$@"; do
  echo "  - $pattern"
done

# Starting and max depth
DEPTH=5
MAX_DEPTH=100
DIFF_BASE=""

# Try fetching deeper until we find a merge-base or hit the max depth
while [ -z "$DIFF_BASE" ] && [ "$DEPTH" -le "$MAX_DEPTH" ]; do
  echo "🔄 Trying fetch with depth: $DEPTH"
  git fetch --deepen=5 origin "$CI_MERGE_REQUEST_TARGET_BRANCH_NAME" > /dev/null 2>&1

  # Try to compute merge-base
  DIFF_BASE=$(git merge-base HEAD origin/"$CI_MERGE_REQUEST_TARGET_BRANCH_NAME" 2> /dev/null)

  if [ -z "$DIFF_BASE" ]; then
    DEPTH=$((DEPTH + 5))
  fi
done

echo "Checking: git diff --name-only ${DIFF_BASE}...HEAD"
# Get the list of modified files
MODIFIED_FILES=$(git diff --name-only "${DIFF_BASE}"...HEAD)

MATCH_FOUND=0
for pattern in "$@"; do
  for tracked_file in $(git ls-files -- "$pattern"); do
    if echo "$MODIFIED_FILES" | grep -qx "$tracked_file"; then
      echo "✅ Match found: $tracked_file"
      MATCH_FOUND=1
      break 2
    fi
  done
done

if [ "$MATCH_FOUND" -eq 1 ]; then
  echo -e "\n✅ One or more matching files were modified."
  label="-${CI_COMMIT_REF_SLUG}"
  registry="${GCP_REGISTRY}/tezos/tezos"
else
  echo -e "\n❌ No matching files were modified."
  label=""
  registry="${GCP_PROTECTED_REGISTRY}/tezos/tezos"
fi

echo "Setting ${NAME}_LABEL=$label"
echo "Setting ${NAME}_REGISTRY=$registry"
echo "${NAME}_LABEL=$label" >> docker-tag.env
echo "${NAME}_REGISTRY=$registry" >> docker-tag.env
